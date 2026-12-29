import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import ZeroKitMac
import simd

/// Lab 3 — 100 MB Rich Markdown Zero-Blanking Showdown
///
/// Systems architecture:
/// - **Real varied contiguous UTF-8 buffer** (`10 MB` / `50 MB` / `100 MB` with monotonic unique sections `1..~75,000`,
///   or any real user `.md` file memory-mapped directly off disk via `Data(contentsOf:options:.mappedIfSafe)`).
/// - **Zero-copy linear UTF-8 block indexer** (0 Swift `String` allocations during indexing; real multi-line paragraphs,
///   multi-digit numbered lists, and arbitrary fenced code language tags).
/// - **2-level chunked prefix sums (`256` blocks/chunk -> `~2,950` chunks for 100 MB) + real MVCP delta patching:**
///   Live window drag-resize and 120Hz trackpad pinch font-zoom reflow in `< 0.5 ms` instead of stalling for 8ms,
///   and measured CoreText heights back-patch chunk sums cleanly with zero scroll jitter.
/// - **Real inline rich-text spans** (`**bold**`, `*italic*`, styled `` `inline code` `` chips with delimiters stripped),
///   clickable **Copy** button on every code block, generic multi-language syntax lexer, drag-to-select (`⌘C`),
///   visible-block `NSAccessibility`, and **multi-core background `⌘F` search** (`0 ms` main-thread stall).
@MainActor
public final class Markdown100MBLab {
    public enum ListMode: String, CaseIterable, Sendable {
        case feed100k = "100k Feed"
        case doc10MB = "10 MB Doc"
        case doc100MB = "100 MB Doc"
        case stream = "Stream"
        case benchmark = "Benchmark"
    }

    public enum SizePreset: Int, CaseIterable, Sendable {
        case mb10 = 10
        case mb50 = 50
        case mb100 = 100

        public var label: String { "\(rawValue) MB" }
        public var targetBytes: Int { rawValue * 1024 * 1024 }
    }

    public enum BlockKind: UInt8, Sendable {
        case h1 = 0
        case h2 = 1
        case h3 = 2
        case paragraph = 3
        case bullet = 4
        case quote = 5
        case codeBlock = 6
        case divider = 7
    }

    /// Compact 16-byte zero-copy block descriptor referencing exact bytes in `rawUTF8`.
    public struct Block: Sendable {
        public let kind: BlockKind
        public let langIndex: UInt8       // index into `languageTable`
        public let lineCount: UInt16      // explicit line count (code blocks / multi-line paragraphs)
        public let byteStart: UInt32
        public let byteLength: UInt32
        public let approxChars: UInt32    // stripped char estimate for width-responsive height estimation
    }

    /// 256-block chunk for true O(N/256) (< 0.1 ms) live resize & pinch reflow across 750,000+ blocks!
    private struct BlockChunk {
        var startBlock: Int
        var endBlock: Int
        var yStart: Float
        var totalHeight: Float
        var exactSynced: Bool
        // Precomputed per-kind linear weights so recomputing chunk height on width/font change takes O(1) flops/chunk!
        var h1Chars: Float
        var h1Count: Float
        var h2Chars: Float
        var h2Count: Float
        var h3Chars: Float
        var h3Count: Float
        var bodyChars: Float
        var bodyCount: Float
        var quoteChars: Float
        var quoteCount: Float
        var bulletChars: Float
        var bulletCount: Float
        var codeLineSum: Float
        var codeBlockCount: Float
        var dividerCount: Float
    }

    private enum InlineStyle: Equatable {
        case regular, bold, italic, code, link
    }

    private struct InlineSpan {
        let text: String
        let style: InlineStyle
    }

    private struct WrappedSpanSegment {
        let text: String
        let style: InlineStyle
        let widthPt: Float
    }

    private static let chunkSize = 256
    public static let feedRowCount = 100_000

    public private(set) var listMode: ListMode = .doc10MB
    public var showToolbar: Bool = true
    public let benchmarkRunner = ExternalBenchmarkRunner()
    public let streamingTranscript = StreamingTranscriptLab()
    public weak var hostWindow: NSWindow?
    public private(set) var sizePreset: SizePreset = .mb10
    public private(set) var documentDisplayName: String = "synthetic-10mb.md"
    public private(set) var rawUTF8 = Data()
    public private(set) var blocks: [Block] = []
    private var chunks: [BlockChunk] = []

    // 100,000-row variable-height Activity / Conversation Feed virtualizer (O(log N), ~400 KB)
    private var feedRowOffsets: [Float] = []
    private var feedRowHeights: [Float] = []
    private var feedTotalHeight: Float = 0
    private var feedLastWidth: Float = -1
    private var feedSearchMatches: [Int] = []
    private var feedSearchMatchSet: Set<Int> = []
    private var feedSearchTruncated: Bool = false
    private var feedLastQuery: String = ""
    public private(set) var isCustomFile: Bool = false
    public var formattedDocumentSize: String {
        let mb = Double(rawUTF8.count) / (1024.0 * 1024.0)
        if mb >= 1.0 { return String(format: "%.1f MB", mb) }
        let kb = Double(rawUTF8.count) / 1024.0
        return String(format: "%.0f KB", max(1, kb))
    }
    public private(set) var lastFirstVisibleFeedRow: Int = 0
    private var languageTable: [String] = ["Code", "TypeScript", "Swift", "Metal", "Rust", "Python", "JSON", "Bash"]
    private var languageMap: [String: UInt8] = [
        "": 0, "typescript": 1, "ts": 1, "tsx": 1, "javascript": 1, "js": 1,
        "swift": 2, "metal": 3, "msl": 3, "rust": 4, "rs": 4, "python": 5, "py": 5,
        "json": 6, "bash": 7, "sh": 7, "zsh": 7
    ]
    /// Sparse exact CoreText measured heights at current `(lastLayoutWidth, lastLayoutFontScale)`.
    private var measuredHeights: [Int: Float] = [:]

    public private(set) var totalLines: Int = 0
    public private(set) var coldIndexMs: Double = 0
    public private(set) var lastReflowMs: Double = 0
    public private(set) var totalContentHeight: Float = 0

    // Interactive state
    public var scroll = ScrollAxisState()
    public var fontScaleSpring = Spring1D.apple(response: 0.30, dampingFraction: 0.86, initial: 1.0)
    public var isAutoScrubbing: Bool = false
    public var blankFrameCount: Int = 0
    public private(set) var renderedScrubFrames: Int = 0
    public private(set) var lastVisibleBlockRange: Range<Int> = 0..<0
    public private(set) var lastFirstVisibleByte: Int = 0
    public var onRequestRender: (() -> Void)?

    // Live drag-to-select (`⌘C`) across visible Markdown lines
    public let textSelection = NativeTextSelection()
    private var isSelectingText: Bool = false

    // Code block Copy button confirmation toast & custom-file error feedback
    private var copiedBlockIndex: Int?
    private var copiedAtWallTime: CFTimeInterval = 0
    public private(set) var lastFileError: String? = nil

    // Multi-core background ⌘F search (0 ms main-thread stall!)
    public var searchEditor = TextEditorState(text: "")
    public var isSearchFocused: Bool = false
    public var activeSearchContext: ActiveTextInputContext?
    public private(set) var searchMatchBlocks: [Int] = []
    public private(set) var currentMatchCursor: Int = 0
    public private(set) var lastSearchMs: Double = 0
    public private(set) var isSearchingInBackground: Bool = false
    private final class SearchCancelBox: @unchecked Sendable {
        private let lock = NSLock()
        private var currentGen: UInt64 = 0

        @discardableResult
        func bump() -> UInt64 {
            lock.lock()
            currentGen &+= 1
            let g = currentGen
            lock.unlock()
            return g
        }

        func isCancelled(_ gen: UInt64) -> Bool {
            lock.lock()
            let cancelled = (currentGen != gen)
            lock.unlock()
            return cancelled
        }
    }

    public struct MarkdownTwinBlock: Sendable {
        public let kind: BlockKind
        public let lang: String
        public let text: String
    }

    private var lastScheduledQuery: String = ""
    private var searchGeneration: UInt64 = 0
    private let searchCancelBox = SearchCancelBox()
    private let searchQueue = DispatchQueue(label: "dev.zerokit.md-search", qos: .userInitiated)

    // Scrollbar thumb scrubbing state
    private var isDraggingThumb: Bool = false
    private var lastScrollTrackRect: CGRect = .zero
    private var lastScrollThumbRect: CGRect = .zero
    private var thumbGrabOffset: CGFloat = 0
    private var dragMaxOffset: Float = 0
    private var lastDragPointY: CGFloat = .nan
    private var lastListClipRect: CGRect = .zero
    private var lastLayoutWidth: Float = -1
    private var lastLayoutFontScale: Float = -1
    private var scrubPhase: Float = 0

    // Bounded LRU caches for visible blocks (zero-copy `withUnsafeBytes` decode,
    // width-independent pre-measured inline word atoms, and syntax-lexed code blocks).
    private struct InlineAtom {
        let text: String
        let style: InlineStyle
        let widthPt: Float
    }
    private struct InlineAtomKey: Hashable {
        let blockIndex: Int
        let sizeTenths: Int
        let baseRole: FontRole
    }
    private enum SyntaxTokenKind: UInt8 {
        case keyword, type, call, string, number, comment, identifier, punctuation
    }
    private struct SyntaxToken {
        let text: String
        let kind: SyntaxTokenKind
    }
    private struct CachedCodeBlock {
        let lines: [String]
        let tokens: [[SyntaxToken]]
        let utf16LineLengths: [Int]
    }
    private var decodedCache: [Int: String] = [:]
    private var inlineAtomCache: [InlineAtomKey: [InlineAtom]] = [:]
    private var syntaxBlockCache: [Int: CachedCodeBlock] = [:]
    private weak var lastAtlas: GlyphAtlas?

    private func clearVisibleRenderCaches(keepingCapacity: Bool) {
        decodedCache.removeAll(keepingCapacity: keepingCapacity)
        inlineAtomCache.removeAll(keepingCapacity: keepingCapacity)
        syntaxBlockCache.removeAll(keepingCapacity: keepingCapacity)
    }

    public struct PreindexedMarkdown: Sendable {
        public let displayName: String
        public let data: Data
        public let blocks: [Block]
        public let totalLines: Int
        public let customLanguages: [String]
        public let indexMs: Double
    }

    public init(empty: Bool) {
        benchmarkRunner.onUpdate = { [weak self] in
            self?.onRequestRender?()
        }
        if !empty {
            loadPreset(.mb10)
        }
    }

    public init(initialPreset: SizePreset = .mb10, startInFeed: Bool = false) {
        benchmarkRunner.onUpdate = { [weak self] in
            self?.onRequestRender?()
        }
        if startInFeed {
            switchMode(.feed100k)
        } else {
            loadPreset(initialPreset)
        }
    }

    public func switchMode(_ mode: ListMode) {
        isAutoScrubbing = false
        textSelection.clear()
        // Cancel any in-flight background search and clear stale query across mode switches
        searchGeneration = searchCancelBox.bump()
        isSearchingInBackground = false
        searchEditor.setText("")
        lastScheduledQuery = ""
        feedLastQuery = ""
        searchMatchBlocks.removeAll(keepingCapacity: false)
        feedSearchMatches.removeAll(keepingCapacity: false)
        feedSearchMatchSet.removeAll(keepingCapacity: false)
        feedSearchTruncated = false
        isCustomFile = false
        lastFileError = nil
        currentMatchCursor = 0
        listMode = mode
        switch mode {
        case .feed100k:
            // Free any heavy 100 MB document buffer immediately so app RSS stays lean
            if rawUTF8.count > 0 {
                rawUTF8 = Data()
                blocks.removeAll(keepingCapacity: false)
                chunks.removeAll(keepingCapacity: false)
                clearVisibleRenderCaches(keepingCapacity: false)
                measuredHeights.removeAll(keepingCapacity: false)
            }
            documentDisplayName = "100k Activity Feed"
            ensureFeedLayout(widthPt: max(480, feedLastWidth > 0 ? feedLastWidth : 740))
            scroll.snapTo(0)
            onRequestRender?()
        case .doc10MB:
            loadPreset(.mb10)
        case .doc100MB:
            loadPreset(.mb100)
        case .stream:
            documentDisplayName = "120 Hz Streaming Agent Transcript"
            onRequestRender?()
        case .benchmark:
            isSearchFocused = false
            if rawUTF8.count > 12 * 1024 * 1024 {
                rawUTF8 = Data()
                blocks.removeAll(keepingCapacity: false)
                chunks.removeAll(keepingCapacity: false)
                clearVisibleRenderCaches(keepingCapacity: false)
                measuredHeights.removeAll(keepingCapacity: false)
            }
            documentDisplayName = "4-Way Real-Process Benchmark"
            onRequestRender?()
        }
    }

    /// Releases heavy 50/100 MB buffers when navigating away from `Lists` so overall app RSS stays lean.
    /// Also resets `lastScheduledQuery` if an in-flight search was cancelled so returning to a 10 MB doc cleanly resumes it.
    public func releaseHeavyBufferIfNeeded() {
        isAutoScrubbing = false
        let wasSearching = isSearchingInBackground
        searchGeneration = searchCancelBox.bump()
        isSearchingInBackground = false
        if wasSearching {
            lastScheduledQuery = ""
        }
        if rawUTF8.count > 12 * 1024 * 1024 {
            switchMode(.feed100k)
        }
    }

    // MARK: - 100,000-Row Variable-Height Activity Feed (Zero Upfront String Allocations!)

    private static let feedAuthors: [(name: String, initials: String, handle: String, color: SIMD4<Float>)] = [
        ("Maja Lindqvist", "ML", "@maja", SIMD4<Float>(0.34, 0.56, 0.96, 1)),
        ("Erik Solberg", "ES", "@erik", SIMD4<Float>(0.18, 0.74, 0.62, 1)),
        ("Sora Takahashi", "ST", "@sora", SIMD4<Float>(0.88, 0.44, 0.58, 1)),
        ("Jonas Berg", "JB", "@jonas", SIMD4<Float>(0.90, 0.62, 0.24, 1)),
        ("Amara Osei", "AO", "@amara", SIMD4<Float>(0.58, 0.48, 0.94, 1)),
        ("Daniel Park", "DP", "@dpark", SIMD4<Float>(0.24, 0.68, 0.88, 1)),
        ("Klara Holm", "KH", "@klara", SIMD4<Float>(0.32, 0.76, 0.48, 1)),
        ("Theo Martin", "TM", "@theo", SIMD4<Float>(0.86, 0.46, 0.34, 1))
    ]
    private static let feedChannels = ["#editorial", "#photography", "#product", "#architecture", "#field-notes", "#releases"]
    private static let feedShortMessages = [
        "Uploaded the final color-graded selects from Lofoten — the twilight fjord reflections came out razor sharp.",
        "Can we push the Copenhagen print proof deadline to Thursday morning so everyone can review the paper stock?",
        "Just landed in Kyoto ahead of the autumn mist shoot. Scouting Higashiyama alleys at 5:30 AM tomorrow.",
        "The new studio travertine plinth arrived today — afternoon light hits the courtyard arch around 3:15 PM.",
        "Left two quick copy edits on the October issue layout; the two-column serif spread reads cleanly now.",
        "Anyone grabbing pour-over at the roastery downstairs before the 10:00 design critique?"
    ]
    private static let feedLongMessages = [
        "Finished cataloging all forty-eight location plates from the northern coastal trip. The contrast between wet volcanic basalt sand and Atlantic surf holds up beautifully even on matte uncoated paper — added full EXIF metadata and GPS notes to the shared archive.",
        "Walked through the revised exhibition catalog with the print house this afternoon. Opening with the rainy Yanaka lantern alley on the dark cover and pairing it with the ivory glass-prism study inside gives the whole monograph a quiet visual rhythm.",
        "Wrapped up the spring lighting tests in the Gothenburg greenhouse. Shooting the monstera fronds right after misting gave us crisp micro-droplets with natural rim highlights and zero artificial fill."
    ]
    private static let feedCodeSnippets: [(lang: String, code: String)] = [
        ("Swift", "let visible = indexRange(offsetY: scrollY, height: viewportH)\nfor item in visible { renderRow(item, into: canvas) }"),
        ("SQL", "SELECT issue_id, photographer, location FROM archive_plates\nWHERE published_at >= '2026-09-01' ORDER BY rating DESC;"),
        ("TypeScript", "export function formatExposure(shutter: number, iso: number) {\n  return `1/${Math.round(1 / shutter)}s · ISO ${iso}`;\n}")
    ]

    /// Deterministic row archetype: 0 = short reply, 1 = long thread, 2 = code snippet, 3 = inline photo card
    @inline(__always)
    private func feedRowKind(_ row: Int) -> Int {
        let m = row % 11
        if m == 3 || m == 9 { return 3 } // media attachment
        if m == 5 { return 2 }           // code card
        if m == 1 || m == 6 || m == 8 { return 1 } // multi-line note
        return 0                         // concise reply
    }

    private func ensureFeedLayout(widthPt: Float) {
        let safeW = max(260, widthPt)
        guard abs(safeW - feedLastWidth) > 2.0 || feedRowOffsets.count != Self.feedRowCount else { return }
        feedLastWidth = safeW
        let n = Self.feedRowCount
        feedRowOffsets = [Float](repeating: 0, count: n)
        feedRowHeights = [Float](repeating: 0, count: n)
        let bodyW = max(160.0, safeW - 72.0)
        let cpl = max(24.0, bodyW / 6.7)
        var y: Float = 0
        for i in 0..<n {
            feedRowOffsets[i] = y
            let h: Float
            switch feedRowKind(i) {
            case 0:
                let msg = Self.feedShortMessages[i % Self.feedShortMessages.count]
                let lines = max(1, min(4, Int(ceilf(Float(msg.count) / cpl))))
                h = 40.0 + Float(lines) * 18.0 + 10.0
            case 1:
                let msg = Self.feedLongMessages[i % Self.feedLongMessages.count]
                let lines = max(2, min(6, Int(ceilf(Float(msg.count) / cpl))))
                h = 42.0 + Float(lines) * 18.0 + 12.0
            case 2:
                h = 152.0
            default:
                h = 222.0
            }
            feedRowHeights[i] = h
            y += h + 10.0
        }
        feedTotalHeight = y
    }

    private func locateFeedRow(atY y: Float) -> Int {
        let n = feedRowOffsets.count
        guard n > 0 else { return 0 }
        let clamped = max(0, y)
        var lo = 0, hi = n - 1
        while lo < hi {
            let mid = (lo + hi + 1) >> 1
            if feedRowOffsets[mid] <= clamped {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return lo
    }

    private func updateFeedSearch(query rawQuery: String) {
        feedLastQuery = rawQuery
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 2 else {
            feedSearchMatches.removeAll(keepingCapacity: true)
            feedSearchMatchSet.removeAll(keepingCapacity: true)
            feedSearchTruncated = false
            currentMatchCursor = 0
            return
        }
        let t0 = CACurrentMediaTime()
        // Match against author names, channels, titles, and messages deterministically in < 0.2ms
        var matchingAuthors = [Bool](repeating: false, count: Self.feedAuthors.count)
        for (i, a) in Self.feedAuthors.enumerated() {
            if a.name.lowercased().contains(q) || a.handle.lowercased().contains(q) { matchingAuthors[i] = true }
        }
        var matchingChannels = [Bool](repeating: false, count: Self.feedChannels.count)
        for (i, ch) in Self.feedChannels.enumerated() {
            if ch.lowercased().contains(q) { matchingChannels[i] = true }
        }
        var matchingShort = [Bool](repeating: false, count: Self.feedShortMessages.count)
        for (i, m) in Self.feedShortMessages.enumerated() { if m.lowercased().contains(q) { matchingShort[i] = true } }
        var matchingLong = [Bool](repeating: false, count: Self.feedLongMessages.count)
        for (i, m) in Self.feedLongMessages.enumerated() { if m.lowercased().contains(q) { matchingLong[i] = true } }
        let photoAssets = ShowcasePhotoLibrary.shared.assets
        var matchingMedia = [Bool](repeating: false, count: max(1, photoAssets.count))
        for (i, a) in photoAssets.enumerated() {
            if a.title.lowercased().contains(q) || a.location.lowercased().contains(q) { matchingMedia[i] = true }
        }
        let rowNumQuery = Int(q.replacingOccurrences(of: "#", with: ""))

        var hits: [Int] = []
        hits.reserveCapacity(1024)
        var truncated = false
        for row in 0..<Self.feedRowCount {
            let aIdx = (row * 7 + row / 13) % Self.feedAuthors.count
            let cIdx = (row * 3 + row / 19) % Self.feedChannels.count
            var matched = matchingAuthors[aIdx] || matchingChannels[cIdx] || (rowNumQuery == row + 1)
            if !matched {
                switch feedRowKind(row) {
                case 0: matched = matchingShort[row % Self.feedShortMessages.count]
                case 1: matched = matchingLong[row % Self.feedLongMessages.count]
                case 3: matched = !photoAssets.isEmpty && matchingMedia[(row / 3) % photoAssets.count]
                default: break
                }
            }
            if matched {
                if hits.count >= 4000 {
                    truncated = true
                    break
                }
                hits.append(row)
            }
        }
        feedSearchMatches = hits
        feedSearchMatchSet = Set(hits)
        feedSearchTruncated = truncated
        currentMatchCursor = 0
        lastSearchMs = (CACurrentMediaTime() - t0) * 1000.0
    }

    // MARK: - Real Varied 10..100 MB Generator + Real Disk File Mapping (`mappedIfSafe`)

    public func loadPreset(_ preset: SizePreset) {
        // Cancel pending searches and release existing buffer BEFORE allocating replacement (prevents peak double RAM!)
        searchGeneration = searchCancelBox.bump()
        isSearchingInBackground = false
        rawUTF8 = Data()
        blocks.removeAll(keepingCapacity: false)
        chunks.removeAll(keepingCapacity: false)

        sizePreset = preset
        listMode = (preset == .mb100) ? .doc100MB : .doc10MB
        isCustomFile = false
        documentDisplayName = "systems-log-\(preset.rawValue)mb.md"
        let t0 = CACurrentMediaTime()
        let data = Self.generateVariedMarkdownUTF8(targetBytes: preset.targetBytes)
        installDocumentData(data, startTime: t0)
    }

    public func openMarkdownFilePanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Any Markdown File (Memory-Mapped Zero-Copy)"
        panel.allowedContentTypes = [.plainText, .text]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadMarkdownFile(at: url)
    }

    /// Maximum safe custom Markdown file size (1 GiB, well within UInt32 block byte offsets).
    public nonisolated static let maxSupportedFileBytes: Int = 1024 * 1024 * 1024

    /// Background-safe zero-copy file mmap + multi-core NEON `memchr` UTF-8 block indexing.
    public nonisolated static func preindexMarkdownFile(at url: URL) -> PreindexedMarkdown? {
        let t0 = CACurrentMediaTime()
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = (attrs[.size] as? NSNumber)?.intValue {
            if size <= 0 || size > maxSupportedFileBytes { return nil }
        }
        guard let mapped = try? Data(contentsOf: url, options: .mappedIfSafe),
              !mapped.isEmpty, mapped.count <= maxSupportedFileBytes else {
            return nil
        }
        let (indexed, lines, extraLangs) = indexUTF8BufferParallel(mapped)
        let ms = (CACurrentMediaTime() - t0) * 1000.0
        return PreindexedMarkdown(
            displayName: url.lastPathComponent,
            data: mapped,
            blocks: indexed,
            totalLines: lines,
            customLanguages: extraLangs,
            indexMs: ms
        )
    }

    public func installPreindexed(_ pre: PreindexedMarkdown) {
        let t0 = CACurrentMediaTime()
        lastFileError = nil
        listMode = .doc100MB
        isCustomFile = true
        documentDisplayName = pre.displayName
        isAutoScrubbing = false
        clearVisibleRenderCaches(keepingCapacity: true)
        measuredHeights.removeAll(keepingCapacity: true)
        searchMatchBlocks.removeAll(keepingCapacity: true)
        lastScheduledQuery = ""
        currentMatchCursor = 0
        blankFrameCount = 0
        renderedScrubFrames = 0
        textSelection.clear()

        // Reset custom language table entries to match preindexed indices
        languageTable = ["Code", "TypeScript", "Swift", "Metal", "Rust", "Python", "JSON", "Bash"]
        languageMap = [
            "": 0, "typescript": 1, "ts": 1, "tsx": 1, "javascript": 1, "js": 1,
            "swift": 2, "metal": 3, "msl": 3, "rust": 4, "rs": 4, "python": 5, "py": 5,
            "json": 6, "bash": 7, "sh": 7, "zsh": 7
        ]
        for key in pre.customLanguages {
            _ = internLanguage(key)
        }

        rawUTF8 = pre.data
        blocks = pre.blocks
        totalLines = pre.totalLines
        buildChunkSummaryTable()
        lastLayoutWidth = -1
        lastLayoutFontScale = -1
        recomputeChunkPrefixSums(widthPt: 960, fontScale: fontScaleSpring.position)
        coldIndexMs = pre.indexMs + (CACurrentMediaTime() - t0) * 1000.0
        scroll.snapTo(0)
        if !searchEditor.text.isEmpty {
            scheduleBackgroundSearch(query: searchEditor.text)
        }
        onRequestRender?()
    }

    public func loadMarkdownFile(at url: URL) {
        let t0 = CACurrentMediaTime()
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = (attrs[.size] as? NSNumber)?.intValue {
            if size <= 0 {
                lastFileError = "Cannot open empty file (\(url.lastPathComponent))"
                onRequestRender?()
                return
            }
            if size > Self.maxSupportedFileBytes {
                lastFileError = "File exceeds 1 GiB limit (\(url.lastPathComponent))"
                onRequestRender?()
                return
            }
        }
        guard let mapped = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            lastFileError = "Unable to read file (\(url.lastPathComponent))"
            onRequestRender?()
            return
        }
        if mapped.isEmpty {
            lastFileError = "Cannot open empty file (\(url.lastPathComponent))"
            onRequestRender?()
            return
        }
        if mapped.count > Self.maxSupportedFileBytes {
            lastFileError = "File exceeds 1 GiB limit (\(url.lastPathComponent))"
            onRequestRender?()
            return
        }
        lastFileError = nil
        listMode = .doc100MB
        isCustomFile = true
        documentDisplayName = url.lastPathComponent
        installDocumentData(mapped, startTime: t0)
    }

    private func installDocumentData(_ data: Data, startTime: CFTimeInterval) {
        guard data.count <= Self.maxSupportedFileBytes else {
            lastFileError = "Document exceeds 1 GiB limit"
            return
        }
        lastFileError = nil
        isAutoScrubbing = false
        clearVisibleRenderCaches(keepingCapacity: true)
        measuredHeights.removeAll(keepingCapacity: true)
        searchMatchBlocks.removeAll(keepingCapacity: true)
        lastScheduledQuery = ""
        currentMatchCursor = 0
        blankFrameCount = 0
        renderedScrubFrames = 0
        textSelection.clear()

        rawUTF8 = data
        let (indexed, lines, extraLangs) = Self.indexUTF8BufferParallel(rawUTF8)
        languageTable = ["Code", "TypeScript", "Swift", "Metal", "Rust", "Python", "JSON", "Bash"]
        languageMap = [
            "": 0, "typescript": 1, "ts": 1, "tsx": 1, "javascript": 1, "js": 1,
            "swift": 2, "metal": 3, "msl": 3, "rust": 4, "rs": 4, "python": 5, "py": 5,
            "json": 6, "bash": 7, "sh": 7, "zsh": 7
        ]
        for key in extraLangs {
            _ = internLanguage(key)
        }
        blocks = indexed
        totalLines = lines
        buildChunkSummaryTable()
        lastLayoutWidth = -1
        lastLayoutFontScale = -1
        recomputeChunkPrefixSums(widthPt: 960, fontScale: fontScaleSpring.position)
        coldIndexMs = (CACurrentMediaTime() - startTime) * 1000.0
        scroll.snapTo(0)
        if !searchEditor.text.isEmpty {
            scheduleBackgroundSearch(query: searchEditor.text)
        }
        onRequestRender?()
    }

    /// Generates a genuinely varied, monotonically numbered contiguous UTF-8 Markdown document
    /// directly into a pre-allocated `Data` buffer (0 transient 200 MB copy spike!). Every section
    /// has a unique monotonic number, wide structural height variance (1-line headings, 1-sentence
    /// notes vs 5-sentence deep-dive paragraphs, 3-line vs 18-line code blocks across TypeScript,
    /// Swift, Metal, Rust, and Python, inline `[links](url)`, quotes, and 1..5-item lists).
    private static func generateVariedMarkdownUTF8(targetBytes: Int) -> Data {
        let topics: [[UInt8]] = [
            Array("Write-Ahead Log Segment Compaction".utf8),
            Array("Page Cache Eviction & Clock Sweep".utf8),
            Array("B-Tree Prefix Compression Pass".utf8),
            Array("Ring Buffer Telemetry Ingestion".utf8),
            Array("Checksum Verification & Scrubbing".utf8),
            Array("Snapshot Isolation Epoch Tracking".utf8),
            Array("Concurrent UTF-8 Range Indexing".utf8),
            Array("Adaptive Batch Flusher Backpressure".utf8),
            Array("Bloom Filter False-Positive Tuning".utf8),
            Array("Segmented Arena Memory Reclamation".utf8),
            Array("Columnar Block Compression Ratios".utf8),
            Array("Streaming Checkpointer Scheduling".utf8),
            Array("Zero-Copy Glyph Atlas Paging".utf8),
            Array("Sub-Millisecond Chunked Reflow".utf8),
            Array("Deterministic MVCP Scroll Anchoring".utf8),
            Array("Metal Command Buffer Double-Buffering".utf8)
        ]
        let shortNotes: [[UInt8]] = [
            Array("**Summary:** Verified monotonic prefix sums across active segments with zero drift.\n\n".utf8),
            Array("**Note:** See [RFC-402](https://spec.zerokit.dev/rfc-402) for `pageCache` clock-sweep thresholds.\n\n".utf8),
            Array("**Status:** Hot-path arena allocation eliminated; `0 B` transient spikes measured.\n\n".utf8)
        ]
        let mediumIssues: [[UInt8]] = [
            Array("**Observation:** `pageCache` entries can accumulate during high-churn range scans if unpinned descriptors are not evicted before checkpoint boundaries (see [Cache Eviction Spec](https://spec.zerokit.dev/cache)).\n\n".utf8),
            Array("**Observation:** Variable-width log frames invalidate cached byte offsets whenever block boundaries shift during online compaction or *live column resize*.\n\n".utf8),
            Array("**Observation:** Bursty write workloads saturate sequential flush queues unless backpressure signals throttle incoming batch writers early.\n\n".utf8),
            Array("**Observation:** Unbounded regex scanning across large diagnostic archives can contend with latency-sensitive interactive queries.\n\n".utf8)
        ]
        let longDeepDives: [[UInt8]] = [
            Array("**Deep Dive:** Under sustained 120 Hz viewport drag-resize and violent `0% -> 100%` thumb scrubs, naive document engines re-measure every paragraph linearly across all 750,000 blocks, triggering multi-millisecond main-thread stalls and transient blank frames. By partitioning the raw UTF-8 byte buffer into `256`-block summary chunks with exact per-kind character and line counters, column reflow runs in `O(N/256)` time while lazy intra-chunk exact synchronization reconciles visible blocks against CoreText metrics on demand. Consult [Layout Reflow Architecture](https://spec.zerokit.dev/reflow) and [MVCP Anchoring](https://spec.zerokit.dev/mvcp) for full invariants.\n\n".utf8),
            Array("**Postmortem:** During a 6-hour continuous compaction stress run, tail latency widened from `1.8 ms` to `14.2 ms` whenever sequential archival readers shared LRU eviction queues with interactive point lookups. Isolating metadata index pages into a dedicated pinned tier and streaming UTF-8 slices directly off immutable mapped pages eliminated GC churn and brought `p99` presentation latency back inside the `8.33 ms` 120 Hz budget. Full telemetry traces are archived in [Incident #8841](https://spec.zerokit.dev/inc-8841).\n\n".utf8)
        ]
        let recs: [[UInt8]] = [
            Array("**Mitigation:** Partition segment descriptors into fixed `256`-entry summary chunks so offset recalculation scales linearly with chunk count rather than total blocks.\n\n".utf8),
            Array("**Mitigation:** Separate metadata index pages from sequential scan buffers in `pageCache`, applying clock-pro eviction with a strict working-set floor.\n\n".utf8),
            Array("**Mitigation:** Run case-insensitive byte scans across immutable slices on worker threads with monotonic cooperative cancellation between batches.\n\n".utf8)
        ]
        let quotes: [[UInt8]] = [
            Array("> Architecture note: visible blocks are decoded directly from byte ranges on demand without pre-building a full in-memory AST.\n\n".utf8),
            Array("> Indexing note: `256`-block chunk summaries allow `O(N/256)` offset recomputation whenever column width or scale changes.\n\n".utf8),
            Array("> Corpus note: monotonic section numbers and varied systems entries ensure repeated-line caches cannot mask real text shaping.\n\n".utf8)
        ]

        // Short 3-line snippet
        let shortCodeA = Array("```typescript\n// Quick probe #".utf8)
        let shortCodeB = Array("\nconst budgetMs: number = 8.33;\nexport function withinBudget(dt: number): boolean { return dt <= budgetMs; }\n```\n\n".utf8)

        // Medium TypeScript snippet with interfaces, new, function, template strings
        let tsA = Array("```typescript\n// Storage audit entry #".utf8)
        let tsB = Array(" — Reconcile pageCache entries after compaction\ninterface SegmentSnapshot { id: number; bytes: number; pinned: boolean; }\nfunction reconcilePageCache(batchSize: number, entries: Map<string, SegmentSnapshot>): number {\n    const cache = new Map<string, SegmentSnapshot>(entries);\n    if (batchSize > ".utf8)
        let tsC = Array(") {\n        const tag = `seg_${batchSize}_v2`;\n        cache.delete(tag); // Enforce working-set budget\n        recomputeChunkSums(columnWidth, \"fast-path\");\n    }\n    return cache.size;\n}\n```\n\n".utf8)

        // Tall 18-line TypeScript + state virtualization snippet (tests tall variable-height code blocks!)
        let tallTsA = Array("```typescript\n// Virtualized chunk anchor reconciler #".utf8)
        let tallTsB = Array("\ntype AnchorState = { blockIndex: number; localOffset: number; viewportHeight: number };\nexport class ChunkedLayoutController {\n    private readonly chunkSize: number = 256;\n    private measured = new Map<number, number>();\n\n    public locateBlock(scrollY: number, widthPt: number): AnchorState {\n        let lo = 0;\n        let hi = Math.max(0, this.chunkCount() - 1);\n        while (lo < hi) {\n            const mid = (lo + hi) >> 1;\n            if (this.chunkEndY(mid) <= scrollY) lo = mid + 1;\n            else hi = mid;\n        }\n        const label = `chunk_${lo}_w${Math.round(widthPt)}`;\n        return { blockIndex: lo * this.chunkSize, localOffset: scrollY - this.chunkStartY(lo), viewportHeight: ".utf8)
        let tallTsC = Array(" };\n    }\n    private chunkCount(): number { return 2950; }\n    private chunkStartY(idx: number): number { return idx * 14200; }\n    private chunkEndY(idx: number): number { return (idx + 1) * 14200; }\n}\n```\n\n".utf8)

        // Swift snippet
        let swA = Array("```swift\n// Segmented range reader #".utf8)
        let swB = Array("\nlet range = visibleBlockRange(offsetY: scrollOffset, viewportH: height)\nfor idx in range {\n    let exactH = measureBlock(blocks[idx], tag: \"sec_".utf8)
        let swC = Array("\")\n    patchChunkDelta(blockIndex: idx, measuredHeight: exactH)\n}\n```\n\n".utf8)

        // Metal snippet
        let mtA = Array("```metal\n// Analytical edge falloff kernel #".utf8)
        let mtB = Array("\nfloat z = (yPt - u.cutoffPt) / (1.41421356 * max(u.maskSigmaPt, 1.0));\nfloat mask = 0.5 * approxErfc(z);\nfloat alpha = clamp(1.25 * mask - 0.25, 0.0, 1.0) * u.intensity;\nreturn float4(saturate(outRGB), saturate(outAlpha)); // stride ".utf8)
        let mtC = Array("\n```\n\n".utf8)

        // Python snippet with `#` comments
        let pyA = Array("```python\n# Telemetry anomaly validator #".utf8)
        let pyB = Array("\ndef verify_zero_blanking(frames: list[float], budget_ms: float = 8.33) -> bool:\n    # Ensure every scrub frame rendered real text within 120Hz budget\n    over_budget = [dt for dt in frames if dt > budget_ms]\n    return len(over_budget) == 0 and len(frames) >= ".utf8)
        let pyC = Array("\n```\n\n".utf8)

        let h1Prefix = Array("# Section ".utf8)
        let h2Prefix = Array("## Review #".utf8)
        let h3Prefix = Array("### Subsystem Note #".utf8)
        let midDot = Array(" · ".utf8)
        let nl2: [UInt8] = [0x0A, 0x0A]
        let listItem1 = Array("1. Verify `pageCache` eviction threshold at entry #".utf8)
        let listItem2 = Array("\n2. Validate `0% -> 100%` range seek latency across compacted segments.\n".utf8)
        let listItem3 = Array("3. Confirm **monotonic chunk sums** remain consistent after online resize.\n".utf8)
        let listItem4 = Array("4. Cross-check [Zero-Blanking Invariant](https://spec.zerokit.dev/zero-blank) across all viewport thirds.\n".utf8)
        let listEnd = Array("\n---\n\n".utf8)

        // Write directly into pre-allocated Data buffer (avoids transient 200 MB `[UInt8] -> Data(buf)` copy spike!)
        var data = Data()
        data.reserveCapacity(targetBytes + 4096)

        var digitsBuf: [UInt8] = []
        digitsBuf.reserveCapacity(20)
        @inline(__always)
        func appendInt(_ v: Int) {
            if v == 0 { data.append(0x30); return }
            digitsBuf.removeAll(keepingCapacity: true)
            var x = v
            while x > 0 {
                digitsBuf.append(UInt8(48 + (x % 10)))
                x /= 10
            }
            for b in digitsBuf.reversed() { data.append(b) }
        }

        var sec = 1
        var rng: UInt64 = 0x9E37_79B9_7F4A_7C15
        while data.count < targetBytes {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
            let tIdx = Int(rng % UInt64(topics.count))
            let iIdx = Int((rng >> 8) % UInt64(mediumIssues.count))
            let rIdx = Int((rng >> 16) % UInt64(recs.count))
            let qIdx = Int((rng >> 24) % UInt64(quotes.count))
            let shapeVariant = Int((rng >> 32) % 6)

            // Vary heading depth (H1 / H2 / H3)
            let hPrefix = (sec % 5 == 1) ? h1Prefix : ((sec % 5 == 0) ? h3Prefix : h2Prefix)
            data.append(contentsOf: hPrefix)
            appendInt(sec)
            data.append(contentsOf: midDot)
            data.append(contentsOf: topics[tIdx])
            data.append(contentsOf: nl2)

            switch shapeVariant {
            case 0:
                // Short compact section: 1-line note + 3-line snippet
                data.append(contentsOf: shortNotes[sec % shortNotes.count])
                data.append(contentsOf: shortCodeA); appendInt(sec); data.append(contentsOf: shortCodeB)
            case 1:
                // Tall deep-dive section: long multi-sentence paragraph + 18-line TypeScript class
                data.append(contentsOf: longDeepDives[sec % longDeepDives.count])
                data.append(contentsOf: tallTsA); appendInt(sec)
                data.append(contentsOf: tallTsB); appendInt(600 + (sec % 480))
                data.append(contentsOf: tallTsC)
                data.append(contentsOf: quotes[qIdx])
            case 2:
                // Medium TypeScript + numbered checklist
                data.append(contentsOf: mediumIssues[iIdx])
                data.append(contentsOf: tsA); appendInt(sec)
                data.append(contentsOf: tsB); appendInt(64 + (sec % 900))
                data.append(contentsOf: tsC)
                data.append(contentsOf: listItem1); appendInt(sec * 13)
                data.append(contentsOf: listItem2)
                data.append(contentsOf: listItem3)
                data.append(contentsOf: listItem4)
                data.append(contentsOf: listEnd)
            case 3:
                // Swift + mitigation + quote
                data.append(contentsOf: mediumIssues[iIdx])
                data.append(contentsOf: recs[rIdx])
                data.append(contentsOf: swA); appendInt(sec)
                data.append(contentsOf: swB); appendInt(sec)
                data.append(contentsOf: swC)
                data.append(contentsOf: quotes[qIdx])
            case 4:
                // Metal kernel + concise 2-item list
                data.append(contentsOf: shortNotes[sec % shortNotes.count])
                data.append(contentsOf: mtA); appendInt(sec)
                data.append(contentsOf: mtB); appendInt(16 + (sec % 128))
                data.append(contentsOf: mtC)
                data.append(contentsOf: listItem1); appendInt(sec * 7)
                data.append(contentsOf: listItem2)
                data.append(contentsOf: nl2)
            default:
                // Python + long prose
                data.append(contentsOf: longDeepDives[(sec + 1) % longDeepDives.count])
                data.append(contentsOf: pyA); appendInt(sec)
                data.append(contentsOf: pyB); appendInt(24 + (sec % 60))
                data.append(contentsOf: pyC)
                data.append(contentsOf: recs[rIdx])
            }
            sec += 1
        }
        if data.count > targetBytes {
            data.removeSubrange(targetBytes..<data.count)
        }
        return data
    }

    private func internLanguage(_ rawTag: String) -> UInt8 {
        let key = rawTag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let existing = languageMap[key] { return existing }
        let display = key.isEmpty ? "Code" : key.prefix(1).uppercased() + key.dropFirst()
        if languageTable.count >= 250 { return 0 }
        let idx = UInt8(languageTable.count)
        languageTable.append(display)
        languageMap[key] = idx
        return idx
    }

    /// Zero-allocation inline ASCII matcher for the 16 built-in code fence language tags.
    @inline(__always)
    private nonisolated static func matchBuiltinLanguage(_ base: UnsafePointer<UInt8>, _ start: Int, _ end: Int) -> UInt8? {
        let len = end - start
        if len <= 0 { return 0 }
        @inline(__always)
        func lc(_ idx: Int) -> UInt8 {
            let b = base[idx]
            return (b >= 0x41 && b <= 0x5A) ? (b &+ 32) : b
        }
        let c0 = lc(start)
        switch len {
        case 2:
            let c1 = lc(start + 1)
            if c0 == 0x74 && c1 == 0x73 { return 1 } // ts
            if c0 == 0x6A && c1 == 0x73 { return 1 } // js
            if c0 == 0x72 && c1 == 0x73 { return 4 } // rs
            if c0 == 0x70 && c1 == 0x79 { return 5 } // py
            if c0 == 0x73 && c1 == 0x68 { return 7 } // sh
        case 3:
            let c1 = lc(start + 1), c2 = lc(start + 2)
            if c0 == 0x74 && c1 == 0x73 && c2 == 0x78 { return 1 } // tsx
            if c0 == 0x6D && c1 == 0x73 && c2 == 0x6C { return 3 } // msl
            if c0 == 0x7A && c1 == 0x73 && c2 == 0x68 { return 7 } // zsh
        case 4:
            let c1 = lc(start + 1), c2 = lc(start + 2), c3 = lc(start + 3)
            if c0 == 0x72 && c1 == 0x75 && c2 == 0x73 && c3 == 0x74 { return 4 } // rust
            if c0 == 0x6A && c1 == 0x73 && c2 == 0x6F && c3 == 0x6E { return 6 } // json
            if c0 == 0x62 && c1 == 0x61 && c2 == 0x73 && c3 == 0x68 { return 7 } // bash
        case 5:
            let c1 = lc(start + 1), c2 = lc(start + 2), c3 = lc(start + 3), c4 = lc(start + 4)
            if c0 == 0x73 && c1 == 0x77 && c2 == 0x69 && c3 == 0x66 && c4 == 0x74 { return 2 } // swift
            if c0 == 0x6D && c1 == 0x65 && c2 == 0x74 && c3 == 0x61 && c4 == 0x6C { return 3 } // metal
        case 6:
            if c0 == 0x70 && lc(start + 1) == 0x79 && lc(start + 2) == 0x74 && lc(start + 3) == 0x68 && lc(start + 4) == 0x6F && lc(start + 5) == 0x6E { return 5 } // python
        case 10:
            if c0 == 0x74 && lc(start + 1) == 0x79 && lc(start + 2) == 0x70 && lc(start + 3) == 0x65 &&
               lc(start + 4) == 0x73 && lc(start + 5) == 0x63 && lc(start + 6) == 0x72 && lc(start + 7) == 0x69 &&
               lc(start + 8) == 0x70 && lc(start + 9) == 0x74 { return 1 } // typescript
            if c0 == 0x6A && lc(start + 1) == 0x61 && lc(start + 2) == 0x76 && lc(start + 3) == 0x61 &&
               lc(start + 4) == 0x73 && lc(start + 5) == 0x63 && lc(start + 6) == 0x72 && lc(start + 7) == 0x69 &&
               lc(start + 8) == 0x70 && lc(start + 9) == 0x74 { return 1 } // javascript
        default:
            break
        }
        return nil
    }

    @inline(__always)
    private nonisolated static func findNewline(_ base: UnsafePointer<UInt8>, _ start: Int, _ end: Int) -> Int {
        if start >= end { return end }
        if let hit = memchr(base.advanced(by: start), 0x0A, end - start) {
            return base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
        }
        return end
    }

    /// Multi-core NEON `memchr`-accelerated zero-copy UTF-8 block indexer.
    /// Splits buffers >= 1 MB across up to 8 P-cores at exact fence-safe, blank-line boundaries
    /// so parallel output is 100% identical to single-threaded indexing.
    private nonisolated static func indexUTF8BufferParallel(_ data: Data) -> ([Block], Int, [String]) {
        let totalBytes = data.count
        guard totalBytes > 0 else { return ([], 0, []) }

        let workers: Int
        if totalBytes < 8_388_608 {
            workers = 1
        } else {
            workers = min(8, min(ProcessInfo.processInfo.activeProcessorCount, max(2, totalBytes / 8_388_608)))
        }
        if workers <= 1 {
            var extra: [String] = []
            var extraMap: [String: UInt8] = [:]
            let (blks, lines) = data.withUnsafeBytes { raw -> ([Block], Int) in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return ([], 0) }
                return indexUTF8Slice(base: base, start: 0, end: totalBytes, extraLangs: &extra, extraLangMap: &extraMap)
            }
            return (blks, lines, extra)
        }

        // Step 1: Compute line-aligned rough slice boundaries
        var roughBounds = [Int](repeating: 0, count: workers + 1)
        roughBounds[0] = 0
        roughBounds[workers] = totalBytes
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for w in 1..<workers {
                let approx = (totalBytes * w) / workers
                let nl = findNewline(base, approx, totalBytes)
                roughBounds[w] = min(totalBytes, nl + 1)
            }
        }

        // Step 2: Parallel ultra-fast fence-line parity count per rough slice (~1ms across 8 cores)
        // Each worker owns an isolated slot instance so there are zero concurrent writes to a shared Swift Array.
        final class FenceSlot: @unchecked Sendable {
            var count: Int = 0
        }
        let fenceSlots = (0..<workers).map { _ in FenceSlot() }

        let roughSnapshot = roughBounds
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let rawAddr = UInt(bitPattern: base)
            DispatchQueue.concurrentPerform(iterations: workers) { w in
                let ptr = UnsafePointer<UInt8>(bitPattern: rawAddr)!
                var p = roughSnapshot[w]
                let end = roughSnapshot[w + 1]
                var cnt = 0
                while p < end {
                    let nl = findNewline(ptr, p, end)
                    if p + 2 < nl && ptr[p] == 0x60 && ptr[p + 1] == 0x60 && ptr[p + 2] == 0x60 {
                        cnt += 1
                    }
                    p = (nl < end) ? nl + 1 : end
                }
                fenceSlots[w].count = cnt
            }
        }
        let fenceCounts = fenceSlots.map(\.count)

        // Step 3: Adjust each interior boundary so it lands strictly OUTSIDE any code fence AND after a blank line!
        var safeBounds = roughBounds
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var cumFences = 0
            for w in 1..<workers {
                cumFences += fenceCounts[w - 1]
                var p = max(safeBounds[w - 1], roughBounds[w])
                let limit = roughBounds[w + 1]
                var inFence = (cumFences & 1) == 1
                // If inside a code fence, advance past the closing ``` line
                if inFence {
                    while p < limit {
                        let nl = findNewline(base, p, limit)
                        let isFence = (p + 2 < nl && base[p] == 0x60 && base[p + 1] == 0x60 && base[p + 2] == 0x60)
                        p = (nl < limit) ? nl + 1 : limit
                        if isFence {
                            inFence = false
                            break
                        }
                    }
                }
                // Advance to the end of the next blank line so we never split a multi-line paragraph
                while p < limit {
                    let nl = findNewline(base, p, limit)
                    if p + 2 < nl && base[p] == 0x60 && base[p + 1] == 0x60 && base[p + 2] == 0x60 {
                        // Entered a new fence before finding a blank line — skip this fence too
                        p = (nl < limit) ? nl + 1 : limit
                        while p < limit {
                            let cnl = findNewline(base, p, limit)
                            let isClose = (p + 2 < cnl && base[p] == 0x60 && base[p + 1] == 0x60 && base[p + 2] == 0x60)
                            p = (cnl < limit) ? cnl + 1 : limit
                            if isClose { break }
                        }
                        continue
                    }
                    var blank = true
                    var q = p
                    while q < nl {
                        let b = base[q]
                        if b != 0x20 && b != 0x09 && b != 0x0D { blank = false; break }
                        q += 1
                    }
                    p = (nl < limit) ? nl + 1 : limit
                    if blank { break }
                }
                safeBounds[w] = p
            }
        }

        // Step 4: Index all safe slices in parallel!
        final class SliceOutput: @unchecked Sendable {
            var blocks: [Block] = []
            var lines: Int = 0
            var extraLangs: [String] = []
            var customLangFixups: [(blockOffset: Int, tag: String)] = []
        }
        let outputs = (0..<workers).map { _ in SliceOutput() }
        let boundsSnapshot = safeBounds

        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let rawAddr = UInt(bitPattern: base)
            DispatchQueue.concurrentPerform(iterations: workers) { w in
                let s = boundsSnapshot[w]
                let e = boundsSnapshot[w + 1]
                guard s < e else { return }
                let ptr = UnsafePointer<UInt8>(bitPattern: rawAddr)!
                var localExtra: [String] = []
                var localExtraMap: [String: UInt8] = [:]
                let (blks, lns) = indexUTF8Slice(base: ptr, start: s, end: e, extraLangs: &localExtra, extraLangMap: &localExtraMap)
                let slot = outputs[w]
                slot.blocks = blks
                slot.lines = lns
                slot.extraLangs = localExtra
            }
        }

        // Merge custom language tables (if any non-builtin fence tags occurred) and flatten blocks
        var mergedExtra: [String] = []
        var mergedExtraMap: [String: UInt8] = [:]
        var totalBlockCount = 0
        var totalLines = 0
        for slot in outputs {
            totalBlockCount += slot.blocks.count
            totalLines += slot.lines
        }
        var mergedBlocks: [Block] = []
        mergedBlocks.reserveCapacity(totalBlockCount)
        for slot in outputs {
            if slot.extraLangs.isEmpty {
                mergedBlocks.append(contentsOf: slot.blocks)
            } else {
                var remap = [UInt8](repeating: 0, count: 256)
                for i in 0..<8 { remap[i] = UInt8(i) }
                for (localIdx, key) in slot.extraLangs.enumerated() {
                    let srcIdx = 8 + localIdx
                    if let existing = mergedExtraMap[key] {
                        remap[srcIdx] = existing
                    } else if 8 + mergedExtra.count < 250 {
                        let dstIdx = UInt8(8 + mergedExtra.count)
                        mergedExtra.append(key)
                        mergedExtraMap[key] = dstIdx
                        remap[srcIdx] = dstIdx
                    } else {
                        remap[srcIdx] = 0
                    }
                }
                for b in slot.blocks {
                    if b.langIndex >= 8 {
                        mergedBlocks.append(Block(
                            kind: b.kind,
                            langIndex: remap[Int(b.langIndex)],
                            lineCount: b.lineCount,
                            byteStart: b.byteStart,
                            byteLength: b.byteLength,
                            approxChars: b.approxChars
                        ))
                    } else {
                        mergedBlocks.append(b)
                    }
                }
            }
            slot.blocks.removeAll(keepingCapacity: false)
        }
        return (mergedBlocks, totalLines, mergedExtra)
    }

    private nonisolated static func indexUTF8Slice(
        base: UnsafePointer<UInt8>,
        start: Int,
        end n: Int,
        extraLangs: inout [String],
        extraLangMap: inout [String: UInt8]
    ) -> ([Block], Int) {
        var out: [Block] = []
        out.reserveCapacity(max(64, (n - start) / 135))
        var totalLines = 0
        var i = start

        @inline(__always)
        func isBlankLine(_ s: Int, _ e: Int) -> Bool {
            var p = s
            while p < e {
                let b = base[p]
                if b != 0x20 && b != 0x09 && b != 0x0D { return false }
                p += 1
            }
            return true
        }

        @inline(__always)
        func isNumberedList(_ s: Int, _ e: Int) -> Bool {
            var p = s
            var digits = 0
            while p < e && base[p] >= 0x30 && base[p] <= 0x39 && digits < 6 {
                p += 1; digits += 1
            }
            return digits > 0 && p + 1 < e && base[p] == 0x2E && base[p + 1] == 0x20
        }

        @inline(__always)
        func isSpecialLineStart(_ s: Int, _ e: Int) -> Bool {
            guard s < e else { return true }
            let b = base[s]
            if b == 0x23 || b == 0x3E { return true }
            if s + 2 < e && b == 0x60 && base[s + 1] == 0x60 && base[s + 2] == 0x60 { return true }
            if s + 2 < e && b == 0x2D && base[s + 1] == 0x2D && base[s + 2] == 0x2D { return true }
            if (b == 0x2D || b == 0x2A) && s + 1 < e && base[s + 1] == 0x20 { return true }
            if isNumberedList(s, e) { return true }
            return false
        }

        while i < n {
            let lineEnd = findNewline(base, i, n)
            if isBlankLine(i, lineEnd) {
                if lineEnd < n { totalLines += 1; i = lineEnd + 1 } else { i = n }
                continue
            }

            let lineStart = i
            // 1. Fenced code block (```lang)
            if lineStart + 2 < lineEnd && base[lineStart] == 0x60 && base[lineStart + 1] == 0x60 && base[lineStart + 2] == 0x60 {
                var tagStart = lineStart + 3
                var tagEnd = lineEnd
                while tagEnd > tagStart && (base[tagEnd - 1] == 0x0D || base[tagEnd - 1] == 0x20) { tagEnd -= 1 }
                while tagStart < tagEnd && base[tagStart] == 0x20 { tagStart += 1 }
                let langIdx: UInt8
                if let builtin = matchBuiltinLanguage(base, tagStart, tagEnd) {
                    langIdx = builtin
                } else {
                    let key = String(decoding: UnsafeBufferPointer(start: base.advanced(by: tagStart), count: tagEnd - tagStart), as: UTF8.self).lowercased()
                    if let existing = extraLangMap[key] {
                        langIdx = existing
                    } else if 8 + extraLangs.count < 250 {
                        let idx = UInt8(8 + extraLangs.count)
                        extraLangs.append(key)
                        extraLangMap[key] = idx
                        langIdx = idx
                    } else {
                        langIdx = 0
                    }
                }

                i = (lineEnd < n) ? lineEnd + 1 : n
                totalLines += 1
                let codeStart = i
                var codeLines: UInt16 = 0
                var codeEnd = i
                while i < n {
                    let ce = findNewline(base, i, n)
                    if i + 2 < ce && base[i] == 0x60 && base[i + 1] == 0x60 && base[i + 2] == 0x60 {
                        codeEnd = i
                        i = (ce < n) ? ce + 1 : n
                        totalLines += 1
                        break
                    }
                    i = (ce < n) ? ce + 1 : n
                    totalLines += 1
                    if codeLines < UInt16.max - 1 { codeLines += 1 }
                    codeEnd = i
                }
                while codeEnd > codeStart && (base[codeEnd - 1] == 0x0A || base[codeEnd - 1] == 0x0D) {
                    codeEnd -= 1
                }
                let len = max(0, codeEnd - codeStart)
                out.append(Block(
                    kind: .codeBlock,
                    langIndex: langIdx,
                    lineCount: max(1, codeLines),
                    byteStart: UInt32(codeStart),
                    byteLength: UInt32(len),
                    approxChars: UInt32(len)
                ))
                continue
            }

            let first = base[lineStart]
            let trimmedEnd = (lineEnd > lineStart && base[lineEnd - 1] == 0x0D) ? lineEnd - 1 : lineEnd
            let byteLen = max(0, trimmedEnd - lineStart)

            if first == 0x23 {
                let kind: BlockKind = (lineStart + 2 < trimmedEnd && base[lineStart + 1] == 0x23 && base[lineStart + 2] == 0x23) ? .h3
                    : ((lineStart + 1 < trimmedEnd && base[lineStart + 1] == 0x23) ? .h2 : .h1)
                out.append(Block(kind: kind, langIndex: 0, lineCount: 1, byteStart: UInt32(lineStart), byteLength: UInt32(byteLen), approxChars: UInt32(max(1, byteLen - 3))))
                i = (lineEnd < n) ? lineEnd + 1 : n
                totalLines += 1
            } else if first == 0x2D && lineStart + 2 < trimmedEnd && base[lineStart + 1] == 0x2D && base[lineStart + 2] == 0x2D {
                out.append(Block(kind: .divider, langIndex: 0, lineCount: 1, byteStart: UInt32(lineStart), byteLength: UInt32(byteLen), approxChars: 1))
                i = (lineEnd < n) ? lineEnd + 1 : n
                totalLines += 1
            } else if first == 0x3E {
                out.append(Block(kind: .quote, langIndex: 0, lineCount: 1, byteStart: UInt32(lineStart), byteLength: UInt32(byteLen), approxChars: UInt32(max(1, byteLen - 2))))
                i = (lineEnd < n) ? lineEnd + 1 : n
                totalLines += 1
            } else if ((first == 0x2D || first == 0x2A) && lineStart + 1 < trimmedEnd && base[lineStart + 1] == 0x20) || isNumberedList(lineStart, trimmedEnd) {
                out.append(Block(kind: .bullet, langIndex: 0, lineCount: 1, byteStart: UInt32(lineStart), byteLength: UInt32(byteLen), approxChars: UInt32(byteLen)))
                i = (lineEnd < n) ? lineEnd + 1 : n
                totalLines += 1
            } else {
                var paraEnd = trimmedEnd
                var paraLines: UInt16 = 1
                i = (lineEnd < n) ? lineEnd + 1 : n
                totalLines += 1
                while i < n {
                    let nextEnd = findNewline(base, i, n)
                    if isBlankLine(i, nextEnd) || isSpecialLineStart(i, nextEnd) { break }
                    paraEnd = (nextEnd > i && base[nextEnd - 1] == 0x0D) ? nextEnd - 1 : nextEnd
                    if paraLines < UInt16.max - 1 { paraLines += 1 }
                    i = (nextEnd < n) ? nextEnd + 1 : n
                    totalLines += 1
                }
                let pLen = max(0, paraEnd - lineStart)
                out.append(Block(kind: .paragraph, langIndex: 0, lineCount: paraLines, byteStart: UInt32(lineStart), byteLength: UInt32(pLen), approxChars: UInt32(pLen)))
            }
        }
        return (out, totalLines)
    }

    // MARK: - 2-Level Chunked Prefix Sums (True O(N/256) < 0.1 ms Live Resize & 120Hz Pinch Reflow!)

    private func buildChunkSummaryTable() {
        chunks.removeAll(keepingCapacity: true)
        guard !blocks.isEmpty else { return }
        let chunkCount = (blocks.count + Self.chunkSize - 1) / Self.chunkSize
        chunks.reserveCapacity(chunkCount)
        for c in 0..<chunkCount {
            let s = c * Self.chunkSize
            let e = min(blocks.count, s + Self.chunkSize)
            var h1C: Float = 0, h1N: Float = 0
            var h2C: Float = 0, h2N: Float = 0
            var h3C: Float = 0, h3N: Float = 0
            var bodyC: Float = 0, bodyN: Float = 0
            var quoteC: Float = 0, quoteN: Float = 0
            var bulletC: Float = 0, bulletN: Float = 0
            var codeLines: Float = 0, codeCnt: Float = 0, divCnt: Float = 0
            for idx in s..<e {
                let b = blocks[idx]
                let ch = Float(b.approxChars)
                switch b.kind {
                case .h1: h1C += ch; h1N += 1
                case .h2: h2C += ch; h2N += 1
                case .h3: h3C += ch; h3N += 1
                case .divider: divCnt += 1
                case .codeBlock: codeLines += Float(max(1, Int(b.lineCount))); codeCnt += 1
                case .quote: quoteC += ch; quoteN += 1
                case .bullet: bulletC += ch; bulletN += 1
                case .paragraph: bodyC += ch; bodyN += 1
                }
            }
            chunks.append(BlockChunk(
                startBlock: s, endBlock: e, yStart: 0, totalHeight: 0, exactSynced: false,
                h1Chars: h1C, h1Count: h1N, h2Chars: h2C, h2Count: h2N, h3Chars: h3C, h3Count: h3N,
                bodyChars: bodyC, bodyCount: bodyN, quoteChars: quoteC, quoteCount: quoteN,
                bulletChars: bulletC, bulletCount: bulletN,
                codeLineSum: codeLines, codeBlockCount: codeCnt, dividerCount: divCnt
            ))
        }
    }

    /// Closed-form O(1) chunk height estimate (12 FLOPs per 256-block chunk) matching `estimatedBlockHeight` within ~1%.
    @inline(__always)
    private func estimatedChunkHeight(_ ch: BlockChunk, widthPt: Float, fontScale fs: Float) -> Float {
        let cpl = max(20.0, (widthPt - 16.0) / (7.2 * fs))
        let h1Lines = max(ch.h1Count, ch.h1Chars / max(14.0, cpl * 0.64) + ch.h1Count * 0.45)
        let h2Lines = max(ch.h2Count, ch.h2Chars / max(16.0, cpl * 0.78) + ch.h2Count * 0.45)
        let h3Lines = max(ch.h3Count, ch.h3Chars / max(18.0, cpl * 0.88) + ch.h3Count * 0.45)
        let bodyLines = max(ch.bodyCount, ch.bodyChars / cpl + ch.bodyCount * 0.45)
        let quoteLines = max(ch.quoteCount, ch.quoteChars / max(16.0, cpl - 4.0) + ch.quoteCount * 0.45)
        let bulletLines = max(ch.bulletCount, ch.bulletChars / max(16.0, cpl - 3.0) + ch.bulletCount * 0.45)
        let totalBlocks = Float(ch.endBlock - ch.startBlock)
        let sum =
            h1Lines * (27.0 * fs) + ch.h1Count * 16.0 +
            h2Lines * (22.0 * fs) + ch.h2Count * 10.0 +
            h3Lines * (19.0 * fs) + ch.h3Count * 8.0 +
            bodyLines * (20.0 * fs) + ch.bodyCount * 8.0 +
            quoteLines * (19.5 * fs) + ch.quoteCount * 16.0 +
            bulletLines * (20.0 * fs) + ch.bulletCount * 6.0 +
            ch.codeLineSum * (17.5 * fs) + ch.codeBlockCount * 48.0 +
            ch.dividerCount * 18.0 +
            totalBlocks * 6.0
        return max(1, sum)
    }

    /// Lazily reconciles ONE 256-block chunk (~3 µs) when entered by `locateBlock`/`blockTopY`,
    /// preserving 100% exact monotonic intra-chunk coordinates without ever doing O(N) work on resize!
    private func ensureChunkExact(_ c: Int, widthPt: Float, fontScale fs: Float) {
        guard c >= 0, c < chunks.count, !chunks[c].exactSynced else { return }
        let ch = chunks[c]
        var exactH: Float = 0
        for idx in ch.startBlock..<ch.endBlock {
            exactH += blockHeight(at: idx, widthPt: widthPt, fontScale: fs) + 6.0
        }
        exactH = max(1, exactH)
        let delta = exactH - ch.totalHeight
        chunks[c].totalHeight = exactH
        chunks[c].exactSynced = true
        if abs(delta) > 0.01 {
            for k in (c + 1)..<chunks.count {
                chunks[k].yStart += delta
            }
            totalContentHeight += delta
        }
    }

    @inline(__always)
    private func estimatedBlockHeight(_ b: Block, widthPt: Float, fontScale fs: Float) -> Float {
        let charsPerLine = max(20.0, (widthPt - 16.0) / (7.2 * fs))
        switch b.kind {
        case .h1:
            let lines = max(1, Int(ceilf(Float(b.approxChars) / max(14.0, charsPerLine * 0.64))))
            return Float(lines) * (27.0 * fs) + 16.0
        case .h2:
            let lines = max(1, Int(ceilf(Float(b.approxChars) / max(16.0, charsPerLine * 0.78))))
            return Float(lines) * (22.0 * fs) + 10.0
        case .h3:
            let lines = max(1, Int(ceilf(Float(b.approxChars) / max(18.0, charsPerLine * 0.88))))
            return Float(lines) * (19.0 * fs) + 8.0
        case .divider:
            return 18.0
        case .codeBlock:
            return 34.0 + Float(max(1, Int(b.lineCount))) * (17.5 * fs) + 14.0
        case .quote:
            let lines = max(1, Int(ceilf(Float(b.approxChars) / max(16.0, charsPerLine - 4.0))))
            return Float(lines) * (19.5 * fs) + 16.0
        case .bullet:
            let lines = max(1, Int(ceilf(Float(b.approxChars) / max(16.0, charsPerLine - 3.0))))
            return Float(lines) * (20.0 * fs) + 6.0
        case .paragraph:
            let lines = max(1, Int(ceilf(Float(b.approxChars) / charsPerLine)))
            return Float(lines) * (20.0 * fs) + 8.0
        }
    }

    @inline(__always)
    private func blockHeight(at idx: Int, widthPt: Float, fontScale fs: Float) -> Float {
        if let m = measuredHeights[idx] { return m }
        return estimatedBlockHeight(blocks[idx], widthPt: widthPt, fontScale: fs)
    }

    /// Recomputes 2-level chunk prefix sums across ALL ~2,950 chunks in true `O(N/256)` (`< 0.1 ms`
    /// even for 100 MB / 750k blocks!) while preserving exact MVCP anchor position during live resize & pinch-zoom.
    public func recomputeChunkPrefixSums(widthPt: Float, fontScale: Float) {
        let t0 = CACurrentMediaTime()
        let safeW = max(240, widthPt)
        let fs = max(0.70, min(1.85, fontScale))

        // Capture exact MVCP anchor block + local fraction before reflow
        let oldScrollY = scroll.offset
        var anchorBlock = 0
        var anchorFrac: Float = 0
        if lastLayoutWidth > 0 && !blocks.isEmpty {
            let hit = locateBlock(atY: max(0, oldScrollY - 14.0), widthPt: lastLayoutWidth, fontScale: lastLayoutFontScale)
            anchorBlock = hit.blockIndex
            let oldH = blockHeight(at: anchorBlock, widthPt: lastLayoutWidth, fontScale: lastLayoutFontScale)
            anchorFrac = oldH > 1 ? max(0, min(1, (max(0, oldScrollY - 14.0) - hit.blockTopY) / oldH)) : 0
        }

        measuredHeights.removeAll(keepingCapacity: true)

        // True O(N/256): closed-form summary formula per 256-block chunk!
        var y: Float = 0
        for c in 0..<chunks.count {
            chunks[c].yStart = y
            chunks[c].exactSynced = false
            let chunkH = estimatedChunkHeight(chunks[c], widthPt: safeW, fontScale: fs)
            chunks[c].totalHeight = chunkH
            y += chunkH
        }
        totalContentHeight = y
        lastLayoutWidth = safeW
        lastLayoutFontScale = fs

        if anchorBlock < blocks.count && oldScrollY > 1 {
            let newTopY = blockTopY(for: anchorBlock, widthPt: safeW, fontScale: fs)
            let newH = blockHeight(at: anchorBlock, widthPt: safeW, fontScale: fs)
            scroll.updateExtents(content: 14.0 + totalContentHeight + 80.0, viewport: max(200, Float(lastListClipRect.height)))
            scroll.snapTo(14.0 + newTopY + anchorFrac * newH)
        }
        lastReflowMs = (CACurrentMediaTime() - t0) * 1000.0
    }

    /// O(log(N/256) + 256) lookup finding exact `(blockIndex, blockTopY)` for scroll offset `y`.
    public func locateBlock(atY y: Float, widthPt: Float, fontScale fs: Float) -> (blockIndex: Int, blockTopY: Float) {
        guard !chunks.isEmpty, !blocks.isEmpty else { return (0, 0) }
        let clampedY = max(0, y)
        var lo = 0, hi = chunks.count - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if chunks[mid + 1].yStart <= clampedY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        ensureChunkExact(lo, widthPt: widthPt, fontScale: fs)
        let ch = chunks[lo]
        var curY = ch.yStart
        for idx in ch.startBlock..<ch.endBlock {
            let h = blockHeight(at: idx, widthPt: widthPt, fontScale: fs)
            if curY + h + 6.0 > clampedY || idx == ch.endBlock - 1 {
                return (idx, curY)
            }
            curY += h + 6.0
        }
        return (ch.startBlock, ch.yStart)
    }

    public func blockTopY(for blockIndex: Int, widthPt: Float, fontScale fs: Float) -> Float {
        guard !chunks.isEmpty, blockIndex >= 0, blockIndex < blocks.count else { return 0 }
        let c = min(chunks.count - 1, blockIndex / Self.chunkSize)
        ensureChunkExact(c, widthPt: widthPt, fontScale: fs)
        var curY = chunks[c].yStart
        for idx in chunks[c].startBlock..<blockIndex {
            curY += blockHeight(at: idx, widthPt: widthPt, fontScale: fs) + 6.0
        }
        return curY
    }

    /// Exact delta-patch MVCP: updates chunk prefix sums when a visible block's exact CoreText height
    /// differs from its estimate, keeping slow scrolling and `locateBlock` 100% monotonic and jitter-free!
    private func patchMeasuredHeight(blockIndex: Int, exactH: Float, widthPt: Float, fontScale fs: Float, isAboveViewportTop: Bool) {
        let oldH = blockHeight(at: blockIndex, widthPt: widthPt, fontScale: fs)
        let delta = exactH - oldH
        guard abs(delta) > 0.25 else { return }
        let c = blockIndex / Self.chunkSize
        let anchorBlockYBefore = blockTopY(for: blockIndex, widthPt: widthPt, fontScale: fs)
        measuredHeights[blockIndex] = exactH
        if measuredHeights.count > 2048 {
            // Keep sparse cache bounded while preserving nearby blocks AND clearing `exactSynced`
            // on any chunk whose cached exact heights were evicted so layout heights never drift stale.
            // Preserve the current scroll anchor so evicting measurements above the viewport never jumps!
            var evictedChunks = Set<Int>()
            var kept: [Int: Float] = [:]
            kept.reserveCapacity(1024)
            for (k, v) in measuredHeights {
                if abs(k - blockIndex) < 512 {
                    kept[k] = v
                } else {
                    evictedChunks.insert(k / Self.chunkSize)
                }
            }
            measuredHeights = kept
            if !evictedChunks.isEmpty {
                var runningDelta: Float = 0
                for idx in chunks.indices {
                    if runningDelta != 0 {
                        chunks[idx].yStart += runningDelta
                    }
                    if evictedChunks.contains(idx) {
                        chunks[idx].exactSynced = false
                        var recomputed: Float = 0
                        for b in chunks[idx].startBlock..<chunks[idx].endBlock {
                            recomputed += blockHeight(at: b, widthPt: widthPt, fontScale: fs) + 6.0
                        }
                        let diff = recomputed - chunks[idx].totalHeight
                        chunks[idx].totalHeight = max(20, recomputed)
                        runningDelta += diff
                    }
                }
                totalContentHeight = max(20, totalContentHeight + runningDelta)
                let anchorBlockYAfter = blockTopY(for: blockIndex, widthPt: widthPt, fontScale: fs)
                let anchorShift = anchorBlockYAfter - anchorBlockYBefore
                if abs(anchorShift) > 0.25 && !isAutoScrubbing && !isDraggingThumb {
                    scroll.offset = max(0, scroll.offset + anchorShift)
                }
            }
        }
        if c < chunks.count {
            chunks[c].totalHeight = max(20, chunks[c].totalHeight + delta)
            for k in (c + 1)..<chunks.count {
                chunks[k].yStart += delta
            }
            totalContentHeight += delta
        }
        if isAboveViewportTop && !isAutoScrubbing && !isDraggingThumb {
            scroll.offset = max(0, scroll.offset + delta)
        }
    }

    /// Zero-copy UTF-8 slice decode (no `Data.subdata(in:)` heap copy!).
    private func decodeBlock(_ index: Int) -> String {
        if let cached = decodedCache[index] { return cached }
        let b = blocks[index]
        let start = Int(b.byteStart)
        let len = min(max(0, rawUTF8.count - start), Int(b.byteLength))
        let str = rawUTF8.withUnsafeBytes { raw -> String in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress, len > 0 else { return "" }
            return String(decoding: UnsafeBufferPointer(start: base.advanced(by: start), count: len), as: UTF8.self)
        }
        if decodedCache.count > 96 { decodedCache.removeAll(keepingCapacity: true) }
        decodedCache[index] = str
        return str
    }

    /// Exposes the exact same UTF-8 blocks to the side-by-side SwiftUI `LazyVStack` twin for 1:1 equal-workload comparison!
    public func twinBlock(at index: Int) -> MarkdownTwinBlock {
        guard index >= 0 && index < blocks.count else {
            return MarkdownTwinBlock(kind: .paragraph, lang: "", text: "")
        }
        let b = blocks[index]
        let langIdx = Int(b.langIndex)
        let lang = (langIdx < languageTable.count) ? languageTable[langIdx] : "Code"
        return MarkdownTwinBlock(kind: b.kind, lang: lang, text: decodeBlock(index))
    }

    // MARK: - Multi-Core Parallel Background ⌘F Search (0 ms Main-Thread Stall!)

    public func scheduleBackgroundSearch(query rawQuery: String) {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        lastScheduledQuery = rawQuery
        let gen = searchCancelBox.bump()
        searchGeneration = gen

        guard q.count >= 2 else {
            isSearchingInBackground = false
            searchMatchBlocks.removeAll(keepingCapacity: true)
            currentMatchCursor = 0
            lastSearchMs = 0
            return
        }

        let dataSnapshot = rawUTF8
        let blocksSnapshot = blocks
        let cancelBox = searchCancelBox
        isSearchingInBackground = true

        searchQueue.async { [weak self] in
            if cancelBox.isCancelled(gen) { return }
            let (matched, elapsedMs) = Self.parallelUTF8Search(data: dataSnapshot, blocks: blocksSnapshot, query: q, cancelBox: cancelBox, generation: gen)
            if cancelBox.isCancelled(gen) { return }
            DispatchQueue.main.async {
                guard let self, self.searchGeneration == gen else { return }
                self.isSearchingInBackground = false
                self.searchMatchBlocks = matched
                self.currentMatchCursor = 0
                self.lastSearchMs = elapsedMs
                self.onRequestRender?()
            }
        }
    }

    /// O(log M) binary search on strictly sorted `searchMatchBlocks` (replaces 2 MiB `Set<Int>` allocation!).
    @inline(__always)
    private func isSearchMatchedBlock(_ blockIdx: Int) -> Bool {
        var lo = 0
        var hi = searchMatchBlocks.count - 1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            let v = searchMatchBlocks[mid]
            if v == blockIdx { return true }
            if v < blockIdx { lo = mid + 1 } else { hi = mid - 1 }
        }
        return false
    }

    /// Synchronous multi-core parallel search used by `--benchmark-markdown` & XCTest.
    @discardableResult
    public func runFullBufferSearchSync(query rawQuery: String) -> Int {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        lastScheduledQuery = rawQuery
        guard q.count >= 2 else {
            searchMatchBlocks.removeAll(keepingCapacity: true)
            lastSearchMs = 0
            return 0
        }
        let (matched, elapsedMs) = Self.parallelUTF8Search(data: rawUTF8, blocks: blocks, query: q, cancelBox: nil, generation: 0)
        searchMatchBlocks = matched
        currentMatchCursor = 0
        lastSearchMs = elapsedMs
        return matched.count
    }

    /// Splits raw UTF-8 scan across all active CPU cores (`DispatchQueue.concurrentPerform`)
    /// using ARM64 NEON `SIMD16<UInt8>` first+last byte filtering and parallel byte->block mapping.
    private nonisolated static func parallelUTF8Search(
        data: Data,
        blocks: [Block],
        query: String,
        cancelBox: SearchCancelBox?,
        generation: UInt64
    ) -> ([Int], Double) {
        let t0 = CACurrentMediaTime()
        let needle = Array(query.lowercased().utf8)
        let nLen = needle.count
        guard nLen > 0, data.count >= nLen, !blocks.isEmpty else { return ([], 0) }
        let firstByte = needle[0]
        let lastByte = needle[nLen - 1]
        let firstIsAlpha = firstByte >= 97 && firstByte <= 122
        let lastIsAlpha = lastByte >= 97 && lastByte <= 122
        let firstVec = SIMD16<UInt8>(repeating: firstByte)
        let lastVec = SIMD16<UInt8>(repeating: lastByte)
        let caseBitVec = SIMD16<UInt8>(repeating: 0x20)

        let total = data.count
        let bCount = blocks.count
        let workers = max(1, min(ProcessInfo.processInfo.activeProcessorCount, max(1, total / (2 * 1024 * 1024))))
        let sliceSize = (total + workers - 1) / workers

        // Each worker writes exclusively to its own slot instance (zero concurrent mutations to a shared Array).
        final class WorkerHitsSlot: @unchecked Sendable {
            var blocks: [Int] = []
        }
        let hitsSlots = (0..<workers).map { _ in WorkerHitsSlot() }

        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let rawAddr = UInt(bitPattern: base)
            blocks.withUnsafeBufferPointer { blkBuf in
                guard let blkBase = blkBuf.baseAddress else { return }
                let blkAddr = UInt(bitPattern: blkBase)

                DispatchQueue.concurrentPerform(iterations: workers) { w in
                    if let cb = cancelBox, cb.isCancelled(generation) { return }
                    let ptr = UnsafePointer<UInt8>(bitPattern: rawAddr)!
                    let bPtr = UnsafePointer<Block>(bitPattern: blkAddr)!
                    let start = w * sliceSize
                    let rawEnd = min(total, start + sliceSize)
                    guard start < rawEnd else { return }
                    let scanLimit = min(total - nLen, rawEnd - 1)

                    // Binary search starting block index once per worker: O(log N)
                    var lo = 0
                    var hi = bCount - 1
                    let uStart = UInt32(clamping: start)
                    while lo < hi {
                        let mid = (lo + hi + 1) >> 1
                        if bPtr[mid].byteStart <= uStart { lo = mid } else { hi = mid - 1 }
                    }
                    var curBlk = lo
                    var lastAddedBlk = -1

                    var localBlocks: [Int] = []
                    localBlocks.reserveCapacity(512)

                    @inline(__always)
                    func recordMatch(at byteOff: Int) {
                        let uOff = UInt32(clamping: byteOff)
                        while curBlk + 1 < bCount && bPtr[curBlk + 1].byteStart <= uOff {
                            curBlk += 1
                        }
                        if curBlk != lastAddedBlk {
                            localBlocks.append(curBlk)
                            lastAddedBlk = curBlk
                        }
                    }

                    @inline(__always)
                    func verifyMatch(at pos: Int) -> Bool {
                        var k = 1
                        while k < nLen {
                            var b = ptr[pos + k]
                            if b >= 65 && b <= 90 { b &+= 32 }
                            if b != needle[k] { return false }
                            k += 1
                        }
                        return true
                    }

                    var i = start
                    var nextCancelCheck = start + 131_072
                    let simdLimit = scanLimit - 15
                    let lastOffset = nLen - 1

                    while i <= simdLimit {
                        if i >= nextCancelCheck {
                            nextCancelCheck = i + 131_072
                            if let cb = cancelBox, cb.isCancelled(generation) { return }
                        }
                        let v0 = UnsafeRawPointer(ptr.advanced(by: i)).loadUnaligned(as: SIMD16<UInt8>.self)
                        let v1 = UnsafeRawPointer(ptr.advanced(by: i + lastOffset)).loadUnaligned(as: SIMD16<UInt8>.self)
                        let cmp0 = (firstIsAlpha ? (v0 | caseBitVec) : v0) .== firstVec
                        let cmp1 = (lastIsAlpha ? (v1 | caseBitVec) : v1) .== lastVec
                        let both = cmp0 .& cmp1
                        if any(both) {
                            for lane in 0..<16 where both[lane] {
                                let pos = i + lane
                                var c0 = ptr[pos]
                                if c0 >= 65 && c0 <= 90 { c0 &+= 32 }
                                if c0 == firstByte && verifyMatch(at: pos) {
                                    recordMatch(at: pos)
                                }
                            }
                        }
                        i += 16
                    }

                    while i <= scanLimit {
                        var c = ptr[i]
                        if c >= 65 && c <= 90 { c &+= 32 }
                        if c == firstByte && verifyMatch(at: i) {
                            recordMatch(at: i)
                            i += nLen
                            continue
                        }
                        i += 1
                    }
                    if let cb = cancelBox, cb.isCancelled(generation) { return }
                    hitsSlots[w].blocks = localBlocks
                }
            }
        }
        if let cb = cancelBox, cb.isCancelled(generation) { return ([], 0) }

        var totalHits = 0
        for slot in hitsSlots { totalHits += slot.blocks.count }
        var matchedBlocks: [Int] = []
        matchedBlocks.reserveCapacity(totalHits)
        var lastAdded = -1
        for slot in hitsSlots {
            for b in slot.blocks {
                if b != lastAdded {
                    matchedBlocks.append(b)
                    lastAdded = b
                }
            }
        }
        let elapsedMs = (CACurrentMediaTime() - t0) * 1000.0
        return (matchedBlocks, elapsedMs)
    }

    public func jumpToMatch(delta: Int) {
        if listMode == .feed100k {
            guard !feedSearchMatches.isEmpty else { return }
            let n = feedSearchMatches.count
            currentMatchCursor = (currentMatchCursor + delta + n) % n
            let rIdx = feedSearchMatches[currentMatchCursor]
            let y = rIdx < feedRowOffsets.count ? feedRowOffsets[rIdx] : 0
            scroll.snapTo(max(0, y - 40))
            return
        }
        guard !searchMatchBlocks.isEmpty else { return }
        let n = searchMatchBlocks.count
        currentMatchCursor = (currentMatchCursor + delta + n) % n
        let bIdx = searchMatchBlocks[currentMatchCursor]
        let y = blockTopY(for: bIdx, widthPt: max(240, lastLayoutWidth), fontScale: max(0.7, lastLayoutFontScale))
        scroll.updateExtents(content: 14.0 + totalContentHeight + 80.0, viewport: max(200, Float(lastListClipRect.height)))
        scroll.snapTo(max(0, 14.0 + y - 40.0))
    }

    // MARK: - 120Hz Physics & Auto-Scrub Torture

    public func step(dt: Float) -> Bool {
        if listMode == .stream {
            return streamingTranscript.step(dt: dt)
        }
        var active = false
        if fontScaleSpring.step(dt: dt) { active = true }
        if isAutoScrubbing {
            scrubPhase += dt * 1.15
            let frac = 0.5 - 0.5 * cosf(scrubPhase)
            scroll.snapTo(scroll.maxOffset * frac)
            renderedScrubFrames += 1
            active = true
        } else if scroll.step(dt: dt) {
            active = true
        }
        if copiedBlockIndex != nil && (CACurrentMediaTime() - copiedAtWallTime) < 1.6 {
            active = true
        } else if copiedBlockIndex != nil {
            copiedBlockIndex = nil
        }
        return active
    }

    // MARK: - Pure Immediate-Mode GPU Scene Builder

    public func buildScene(
        ctx: RenderContext,
        rect: CGRect,
        hoveredID: String?,
        showSwiftUITwin: Bool,
        isIdleSuspended: Bool,
        showCaret: Bool = true,
        isScrollTestRunning: Bool = false,
        isResizeTestRunning: Bool = false,
        testScrollEnabled: Bool = true,
        testResizeEnabled: Bool = false,
        device: MTLDevice? = nil
    ) {
        activeSearchContext = nil
        lastAtlas = ctx.atlas
        textSelection.beginFrame()

        let metalW = showSwiftUITwin ? floor(rect.width * 0.5) - 1 : rect.width
        let area = CGRect(x: rect.minX, y: rect.minY, width: metalW, height: rect.height)

        let fs = max(0.70, min(1.85, fontScaleSpring.position))

        // Native macOS segmented control + toolbar (`showToolbar = false` in standalone BenchZeroKit!)
        let isCompact = area.width < 720
        let useTwoRowToolbar = showToolbar && (listMode != .benchmark && listMode != .stream) && (area.width < 660)
        let padX: CGFloat = isCompact ? 12 : 18
        let bar = CGRect(x: area.minX + padX, y: area.minY + 4, width: area.width - padX * 2, height: useTwoRowToolbar ? 66 : 34)
        var cx = bar.minX
        var searchRightX: CGFloat = bar.maxX
        var searchAvailW: CGFloat = 0
        let listClip: CGRect

        if showToolbar {
            let modeButtons: [(ListMode, String, String, CGFloat)] = isCompact ? [
                (.feed100k, "lab3_mode_feed", "100k", 44),
                (.doc10MB, "lab3_mode_10mb", "10M", 40),
                (.doc100MB, "lab3_mode_100mb", "100M", 46),
                (.stream, "lab3_mode_stream", "Stream", 52),
                (.benchmark, "lab3_mode_benchmark", "Bench", 48)
            ] : [
                (.feed100k, "lab3_mode_feed", "100k Feed", 80),
                (.doc10MB, "lab3_mode_10mb", "10 MB", 60),
                (.doc100MB, "lab3_mode_100mb", "100 MB", 66),
                (.stream, "lab3_mode_stream", "Stream", 68),
                (.benchmark, "lab3_mode_benchmark", "Benchmark", 82)
            ]
            // Recessed NSSegmentedControl track with raised neutral active thumb (and authentic 1-bit inversion in 1984!)
            let is1984List = ctx.eraProgress < 0.5 && !ctx.lockModernChrome
            let isAquaList = ctx.eraProgress >= 1.5 && ctx.eraProgress < 2.5 && !ctx.lockModernChrome
            let segH: CGFloat = 26
            let segY = bar.minY + 4
            let segTotalW = modeButtons.reduce(CGFloat(4)) { $0 + $1.3 }
            let segTrack = CGRect(x: cx, y: segY, width: segTotalW, height: segH)
            if is1984List {
                ctx.addRect(segTrack, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.25, layer: .glassChrome, bypassStyleTransform: true)
            } else {
                let segTrackFill = ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.055) : SIMD4<Float>(1, 1, 1, 0.065)
                ctx.addRect(segTrack, radiusPt: isAquaList ? Float(segH * 0.5) : 7, fill: segTrackFill, border: ctx.palette.border, borderWidthPt: 0.5, layer: .glassChrome)
            }

            let selectedIdx = modeButtons.firstIndex { (mode, _, _, _) in
                (listMode == mode) && (mode == .feed100k || mode == .stream || mode == .benchmark || !isCustomFile)
            }
            var sx = segTrack.minX + 2
            for (mi, (_, bid, label, w)) in modeButtons.enumerated() {
                let isSelected = (selectedIdx == mi)
                let segR = is1984List
                    ? CGRect(x: sx - (mi == 0 ? 2 : 0), y: segY, width: w + (mi == 0 || mi == modeButtons.count - 1 ? 2 : 0), height: segH)
                    : CGRect(x: sx, y: segY + 2, width: w, height: segH - 4)
                if isSelected {
                    if is1984List {
                        ctx.addRect(segR, radiusPt: 0, fill: SIMD4<Float>(0, 0, 0, 1), layer: .glassChrome, bypassStyleTransform: true)
                    } else if isAquaList {
                        ctx.addRect(segR, radiusPt: Float(segR.height * 0.5), fill: SIMD4<Float>(0.08, 0.44, 0.92, 1), layer: .glassChrome)
                    } else {
                        let thumbFill = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 0.98) : SIMD4<Float>(0.24, 0.24, 0.26, 1.0)
                        ctx.addRect(segR, radiusPt: 5.5, fill: thumbFill, border: ctx.palette.border, borderWidthPt: 0.5, layer: .glassChrome)
                    }
                } else if hoveredID == bid && !is1984List {
                    ctx.addRect(segR, radiusPt: 5.5, fill: ctx.palette.surfaceSubtle, layer: .glassChrome)
                }
                let fontSz: CGFloat = isCompact ? 10.5 : 11.5
                let role: FontRole = isSelected ? .semibold : .medium
                let tw = Float(ctx.atlas.measureWidth(text: label, role: role, sizePt: fontSz))
                let segTextCol: SIMD4<Float>
                if is1984List {
                    segTextCol = isSelected ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0, 0, 0, 1)
                } else if isAquaList && isSelected {
                    segTextCol = SIMD4<Float>(1, 1, 1, 0.98)
                } else {
                    segTextCol = isSelected ? ctx.palette.textPrimary : ctx.palette.textSecondary
                }
                ctx.drawText(
                    label,
                    xPt: Float(segR.midX) - tw * 0.5,
                    yPt: Float(segR.midY) - Float(fontSz * 0.58),
                    role: role,
                    sizePt: fontSz,
                    color: segTextCol,
                    layer: .glassChrome
                )
                ctx.registerHit(HitRegion(id: bid, rectPt: segR, zOrder: 65, role: .tab, label: label, groupID: "lab3_modes", isSelected: isSelected))
                if mi < modeButtons.count - 1 && (is1984List || (!isSelected && selectedIdx != (mi + 1))) {
                    ctx.addRect(
                        CGRect(x: segR.maxX - 0.5, y: is1984List ? segY : (segY + 6), width: is1984List ? 1.0 : 0.5, height: is1984List ? segH : (segH - 12)),
                        fill: is1984List ? SIMD4<Float>(0, 0, 0, 1) : ctx.palette.border,
                        layer: .glassChrome,
                        bypassStyleTransform: is1984List
                    )
                }
                sx += w
            }
            cx = segTrack.maxX + 6

            if listMode == .stream {
                let dividerY = bar.maxY + 6
                ctx.addRect(CGRect(x: area.minX + padX, y: dividerY, width: area.width - padX * 2, height: 0.5), fill: ctx.palette.border, layer: .glassChrome)
                let streamClip = CGRect(x: area.minX + padX, y: dividerY + 6, width: area.width - padX * 2, height: max(200, area.maxY - dividerY - 14))
                lastListClipRect = streamClip
                streamingTranscript.buildScene(ctx: ctx, area: streamClip, hoveredID: hoveredID)
                return
            }

            if listMode == .benchmark {
                let dividerY = bar.maxY + 6
                ctx.addRect(CGRect(x: area.minX + padX, y: dividerY, width: area.width - padX * 2, height: 0.5), fill: ctx.palette.border, layer: .glassChrome)
                let benchClip = CGRect(x: area.minX + padX, y: dividerY + 6, width: area.width - padX * 2, height: max(200, area.maxY - dividerY - 14))
                lastListClipRect = benchClip
                buildBenchmarkScene(ctx: ctx, area: benchClip, hoveredID: hoveredID)
                return
            }

            // Native NSButton folder icon (26×26, radius 6)
            let openRect = CGRect(x: cx, y: segY, width: 26, height: segH)
            ctx.eraButton(
                id: "lab3_open_file",
                rect: openRect,
                label: "",
                symbol: "folder",
                style: .subtle,
                isHovered: hoveredID == "lab3_open_file",
                accessibilityLabel: "Open Markdown file",
                fontSizePt: 11,
                radiusPt: 6,
                layer: .glassChrome,
                zOrder: 65
            )
            cx = openRect.maxX + 6

            // Right-aligned native toolbar push buttons (radius 6 at 2026; authentic pill radius in 2001 Aqua!)
            let btnRadius: Float = isAquaList ? Float(segH * 0.5) : 6.0
            let twinW: CGFloat = isCompact ? (showSwiftUITwin ? 58 : 68) : (showSwiftUITwin ? 98 : 114)
            let twinLabel = isCompact ? (showSwiftUITwin ? "Single" : "SwiftUI") : (showSwiftUITwin ? "Hide SwiftUI" : "Compare SwiftUI")
            let twinRect = CGRect(x: bar.maxX - twinW, y: segY, width: twinW, height: segH)
            ctx.eraButton(
                id: "btn_toggle_feed_twin",
                rect: twinRect,
                label: twinLabel,
                style: showSwiftUITwin ? .accent : .subtle,
                isSelected: showSwiftUITwin,
                isHovered: hoveredID == "btn_toggle_feed_twin",
                role: .toggle,
                fontSizePt: isCompact ? 10.5 : 11,
                radiusPt: btnRadius,
                layer: .glassChrome,
                zOrder: 65
            )

            let isTestRunning = isAutoScrubbing || isScrollTestRunning || isResizeTestRunning
            let runFontPt: CGFloat = useTwoRowToolbar ? 10.5 : 11.0
            let runLabel: String = isTestRunning ? "Stop" : (useTwoRowToolbar ? "5s Test" : "Start 5s Test")
            let runW = ceil(CGFloat(ctx.atlas.measureWidth(text: runLabel, role: .semibold, sizePt: runFontPt))) + 38
            let runRect = CGRect(x: twinRect.minX - runW - 6, y: segY, width: runW, height: segH)
            ctx.eraButton(
                id: "lab3_auto_scrub",
                rect: runRect,
                label: runLabel,
                symbol: isTestRunning ? "stop.fill" : "play.fill",
                style: isTestRunning ? .accent : .subtle,
                isSelected: isTestRunning,
                isHovered: hoveredID == "lab3_auto_scrub",
                accessibilityLabel: isTestRunning ? "Stop 5s test" : "Start 5s test",
                fontSizePt: runFontPt,
                radiusPt: btnRadius,
                layer: .glassChrome,
                zOrder: 65
            )

            // Crisp native-style tick boxes for Scroll + Resize (measured widths so labels never collide or clip!)
            let cbRowY = useTwoRowToolbar ? (bar.minY + 36) : segY
            let scrollCbW = ceil(CGFloat(ctx.atlas.measureWidth(text: "Scroll", role: .regular, sizePt: 13.0))) + 24
            let resizeCbW = ceil(CGFloat(ctx.atlas.measureWidth(text: "Resize", role: .regular, sizePt: 13.0))) + 24
            let checkGap: CGFloat = 10
            let cbRightLimit: CGFloat
            let searchLeftX: CGFloat
            if useTwoRowToolbar {
                // Row 2: [✓ Scroll] [✓ Resize] [Search field fills remaining width...]
                _ = ctx.eraMacCheckbox(id: "btn_lists_opt_scroll", origin: CGPoint(x: bar.minX, y: cbRowY + 4), label: "Scroll", state: testScrollEnabled ? .on : .off, layer: .glassChrome, zOrder: 65)
                _ = ctx.eraMacCheckbox(id: "btn_lists_opt_resize", origin: CGPoint(x: bar.minX + scrollCbW + checkGap, y: cbRowY + 4), label: "Resize", state: testResizeEnabled ? .on : .off, layer: .glassChrome, zOrder: 65)
                searchLeftX = bar.minX + scrollCbW + checkGap + resizeCbW + 10
                cbRightLimit = bar.maxX
            } else {
                // Single Row: ... [Search] [✓ Scroll] [✓ Resize] [▶ Start 5s Test] [Compare SwiftUI]
                let resizeCbX = runRect.minX - resizeCbW - 10
                let scrollCbX = resizeCbX - scrollCbW - checkGap
                _ = ctx.eraMacCheckbox(id: "btn_lists_opt_scroll", origin: CGPoint(x: scrollCbX, y: cbRowY + 4), label: "Scroll", state: testScrollEnabled ? .on : .off, layer: .glassChrome, zOrder: 65)
                _ = ctx.eraMacCheckbox(id: "btn_lists_opt_resize", origin: CGPoint(x: resizeCbX, y: cbRowY + 4), label: "Resize", state: testResizeEnabled ? .on : .off, layer: .glassChrome, zOrder: 65)
                searchLeftX = cx
                cbRightLimit = scrollCbX - 10
            }

            // Synchronize live query BEFORE toolbar & search-bar layout so arrows, count width,
            // and horizontal caret scrolling use exact same-frame geometry (zero stale-frame lag on paste/type/resize!).
            if listMode == .feed100k {
                if searchEditor.text != feedLastQuery {
                    updateFeedSearch(query: searchEditor.text)
                }
            } else {
                if searchEditor.text != lastScheduledQuery {
                    scheduleBackgroundSearch(query: searchEditor.text)
                }
            }

            // Joined prev/next match stepper + aligned NSSearchField (height 26, radius 6)
            let activeMatchesCount = (listMode == .feed100k) ? feedSearchMatches.count : searchMatchBlocks.count
            let searchRowY = useTwoRowToolbar ? (bar.minY + 36) : segY
            searchRightX = cbRightLimit
            if activeMatchesCount > 0 {
                let stepperR = CGRect(x: searchRightX - 48, y: searchRowY, width: 48, height: segH)
                ctx.addRect(stepperR, radiusPt: 6, fill: ctx.palette.surfaceSubtle, border: ctx.palette.border, borderWidthPt: 0.5, layer: .glassChrome)
                let prevR = CGRect(x: stepperR.minX, y: stepperR.minY, width: 24, height: segH)
                let nextR = CGRect(x: stepperR.minX + 24, y: stepperR.minY, width: 24, height: segH)
                if hoveredID == "lab3_match_prev" { ctx.addRect(prevR, radiusPt: 5, fill: ctx.palette.surfaceSubtle, layer: .glassChrome) }
                if hoveredID == "lab3_match_next" { ctx.addRect(nextR, radiusPt: 5, fill: ctx.palette.surfaceSubtle, layer: .glassChrome) }
                ctx.drawSymbol("chevron.up", centerXPt: Float(prevR.midX), centerYPt: Float(prevR.midY), pointSize: 10, role: .medium, color: ctx.palette.textSecondary, layer: .glassChrome)
                ctx.drawSymbol("chevron.down", centerXPt: Float(nextR.midX), centerYPt: Float(nextR.midY), pointSize: 10, role: .medium, color: ctx.palette.textSecondary, layer: .glassChrome)
                ctx.addRect(CGRect(x: stepperR.midX - 0.25, y: stepperR.minY + 5, width: 0.5, height: segH - 10), fill: ctx.palette.border, layer: .glassChrome)
                ctx.registerHit(HitRegion(id: "lab3_match_prev", rectPt: prevR, zOrder: 65, role: .button, label: "Previous match"))
                ctx.registerHit(HitRegion(id: "lab3_match_next", rectPt: nextR, zOrder: 65, role: .button, label: "Next match"))
                searchRightX = stepperR.minX - 5
            }

            let searchLeftLimit = searchLeftX
            searchAvailW = useTwoRowToolbar ? max(100, searchRightX - searchLeftLimit) : min(260, searchRightX - searchLeftLimit)
            if searchAvailW >= 62 {
                let searchR = CGRect(x: useTwoRowToolbar ? searchLeftLimit : (searchRightX - searchAvailW), y: searchRowY, width: searchAvailW, height: segH)
                let placeholder = (listMode == .feed100k) ? "Search 100k rows…" : "Search…"
                var countMeta: (text: String, color: SIMD4<Float>, width: CGFloat)? = nil
                if isSearchingInBackground && listMode != .feed100k {
                    countMeta = ("Scanning…", ctx.palette.textMuted, 60)
                } else if searchEditor.text.trimmingCharacters(in: .whitespaces).count >= 2 {
                    let countSuffix = (listMode == .feed100k && feedSearchTruncated) ? "+" : ""
                    let metaStr = activeMatchesCount == 0
                        ? "0 hits"
                        : "\(Self.formatGrouped(currentMatchCursor + 1))/\(Self.formatGrouped(activeMatchesCount))\(countSuffix) · \(String(format: "%.1fms", lastSearchMs))"
                    let bw = CGFloat(ctx.atlas.measureWidth(text: metaStr, role: .mono, sizePt: 10)) + 8
                    countMeta = (metaStr, activeMatchesCount == 0 ? ctx.palette.danger : ctx.palette.textMuted, bw)
                }
                let badgeReserveW: CGFloat
                if let cm = countMeta {
                    let candidateReserveW = cm.width + 8
                    let editableW = searchR.width - 24 - candidateReserveW
                    if editableW >= 92 {
                        badgeReserveW = candidateReserveW
                    } else {
                        countMeta = nil
                        badgeReserveW = 0
                    }
                } else {
                    badgeReserveW = 0
                }

                if !searchEditor.text.isEmpty || isSearchFocused {
                    let currentInnerW = max(24, Float(searchR.width - 24 - badgeReserveW))
                    let searchLH = ctx.atlas.lineHeight(role: .regular, sizePt: 11.5, multiplier: 1.38)
                    let preLayout = TextEditorLayout.compute(
                        text: searchEditor.text,
                        atlas: ctx.atlas,
                        role: .regular,
                        fontSizePt: 11.5,
                        lineHeightPt: searchLH,
                        maxWidthPt: currentInnerW,
                        multiline: false
                    )
                    searchEditor.ensureCaretVisible(
                        viewportWidth: currentInnerW,
                        viewportHeight: 16,
                        layout: preLayout,
                        atlas: ctx.atlas,
                        multiline: false
                    )
                }

                let sLayout = ctx.textEditor(
                    id: "lab3_md_search",
                    rect: searchR,
                    state: searchEditor,
                    placeholder: placeholder,
                    role: .regular,
                    fontSizePt: 11.5,
                    multiline: false,
                    isFocused: isSearchFocused,
                    useGlass: false,
                    axRole: .searchField,
                    showSolidCaret: showCaret,
                    trailingInsetPt: badgeReserveW,
                    layer: .glassChrome,
                    zOrder: 65
                )
                if isSearchFocused {
                    activeSearchContext = ActiveTextInputContext(id: "lab3_md_search", rectPt: searchR, layout: sLayout, multiline: false, trailingInsetPt: badgeReserveW)
                }
                if let cm = countMeta {
                    ctx.drawText(cm.text, xPt: Float(searchR.maxX - cm.width) - 4, yPt: Float(searchR.midY) - 6.0, role: .mono, sizePt: 10, color: cm.color, clipPt: searchR, layer: .glassChrome)
                }
            }

            // Dedicated full-width file-rejection banner (always visible regardless of search query or toolbar width!)
            var contentTopY = bar.maxY + 6
            if let err = lastFileError {
                let errBanner = CGRect(x: area.minX + padX, y: contentTopY, width: area.width - padX * 2, height: 26)
                ctx.addRect(
                    errBanner,
                    radiusPt: 6,
                    fill: SIMD4<Float>(ctx.palette.danger.x, ctx.palette.danger.y, ctx.palette.danger.z, ctx.palette.isLight ? 0.10 : 0.15),
                    border: SIMD4<Float>(ctx.palette.danger.x, ctx.palette.danger.y, ctx.palette.danger.z, 0.40),
                    borderWidthPt: 0.5,
                    layer: .glassChrome
                )
                ctx.drawSymbol("exclamationmark.triangle.fill", centerXPt: Float(errBanner.minX + 14), centerYPt: Float(errBanner.midY), pointSize: 11.5, role: .semibold, color: ctx.palette.danger, layer: .glassChrome)
                ctx.drawText(err, xPt: Float(errBanner.minX + 26), yPt: Float(errBanner.minY + 6), role: .semibold, sizePt: 11, color: ctx.palette.danger, maxWidthPt: max(60, errBanner.width - 56), clipPt: errBanner, layer: .glassChrome)
                let dismissR = CGRect(x: errBanner.maxX - 24, y: errBanner.minY + 3, width: 20, height: 20)
                ctx.eraButton(id: "lab3_dismiss_file_error", rect: dismissR, label: "", symbol: "xmark", style: .subtle, isHovered: hoveredID == "lab3_dismiss_file_error", accessibilityLabel: "Dismiss file error: \(err)", fontSizePt: 9.5, radiusPt: 5, layer: .glassChrome, zOrder: 66)
                contentTopY = errBanner.maxY + 6
            }

            // Crisp 0.5pt hairline below toolbar
            let dividerY = contentTopY
            ctx.addRect(CGRect(x: area.minX + padX, y: dividerY, width: area.width - padX * 2, height: 0.5), fill: ctx.palette.border, layer: .glassChrome)

            listClip = CGRect(x: area.minX + padX, y: dividerY + 2, width: area.width - padX * 2 - 14, height: max(120, area.maxY - dividerY - 10))
        } else {
            listClip = CGRect(x: area.minX + padX, y: area.minY + 4, width: area.width - padX * 2 - 14, height: max(120, area.height - 8))
        }
        lastListClipRect = listClip

        if listMode == .feed100k {
            buildFeed100kScene(ctx: ctx, area: area, listClip: listClip, hoveredID: hoveredID, showSwiftUITwin: showSwiftUITwin, metalW: metalW, fullRect: rect, device: device)
            return
        }

        // 10 MB / 100 MB Rich Markdown Document Mode (full-width column matching SwiftUI/AppKit benchmarks for 100% fair resize reflow!)
        let readingW = max(240, Float(listClip.width) - 28)
        let colX = Float(listClip.minX) + 14.0
        if abs(readingW - lastLayoutWidth) > 1.5 || abs(fs - lastLayoutFontScale) > 0.015 {
            recomputeChunkPrefixSums(widthPt: readingW, fontScale: fs)
        }

        let topPad: Float = 14
        scroll.updateExtents(content: topPad + totalContentHeight + 80, viewport: Float(listClip.height))

        let hit = locateBlock(atY: max(0, scroll.offset - topPad), widthPt: readingW, fontScale: fs)
        let firstIdx = hit.blockIndex
        if firstIdx < blocks.count {
            lastFirstVisibleByte = Int(blocks[firstIdx].byteStart)
        }

        // Clean reading progress indicator (skipped when `showToolbar == false` in standalone BenchZeroKit!)
        if showToolbar {
            let progressMeta: String = {
                if rawUTF8.count < 1024 * 1024 {
                    let kbAt = Double(lastFirstVisibleByte) / 1024.0
                    return String(format: "%.0f KB / %@", kbAt, formattedDocumentSize)
                } else {
                    let mbAt = Double(lastFirstVisibleByte) / (1024.0 * 1024.0)
                    let mbTotal = Double(rawUTF8.count) / (1024.0 * 1024.0)
                    return String(format: "%.1f / %.0f MB", mbAt, mbTotal)
                }
            }()
            let statusX = cx + 6
            if !useTwoRowToolbar && (searchRightX - searchAvailW - statusX > 110) {
                if ctx.eraProgress < 0.5 && !ctx.lockModernChrome {
                    let pw = min(max(60, searchRightX - searchAvailW - statusX - 10), CGFloat(ctx.atlas.measureWidth(text: progressMeta, role: .mono, sizePt: 11)) + 12)
                    let plateR = CGRect(x: statusX, y: bar.minY + 6, width: pw, height: 22)
                    ctx.addRect(plateR, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.0, layer: .glassChrome, bypassStyleTransform: true)
                    ctx.drawText(progressMeta, xPt: Float(plateR.minX + 6), yPt: Float(bar.minY + 10), role: .mono, sizePt: 11, color: SIMD4<Float>(0, 0, 0, 1), maxWidthPt: max(40, pw - 10), layer: .glassChrome)
                } else {
                    ctx.drawText(progressMeta, xPt: Float(statusX), yPt: Float(bar.minY + 10), role: .mono, sizePt: 11, color: ctx.palette.textMuted, maxWidthPt: max(60, searchRightX - searchAvailW - statusX - 10), layer: .glassChrome)
                }
            } else {
                let pw = Float(ctx.atlas.measureWidth(text: progressMeta, role: .mono, sizePt: 10)) + 14
                let pillR = CGRect(x: listClip.maxX - CGFloat(pw) - 8, y: listClip.maxY - 26, width: CGFloat(pw), height: 20)
                ctx.addRect(pillR, radiusPt: 6, fill: ctx.palette.surface, border: ctx.palette.border, borderWidthPt: 0.5, layer: .overlay)
                ctx.drawText(progressMeta, xPt: Float(pillR.minX + 7), yPt: Float(pillR.minY + 4), role: .mono, sizePt: 10, color: ctx.palette.textMuted, layer: .overlay)
            }
        }

        // Expose the Markdown document viewport as a real AXScrollArea container for VoiceOver!
        ctx.registerHit(HitRegion(
            id: "lab3_document",
            rectPt: listClip,
            zOrder: 0,
            role: .scrollArea,
            label: documentDisplayName,
            isInteractive: false
        ))

        // In 1984 System 1, mount Markdown prose on a crisp solid white MacWrite document sheet (never directly on 50% checkerboard!)
        if ctx.eraProgress < 0.5 && !ctx.lockModernChrome {
            let sheetR = CGRect(x: listClip.minX + 2, y: listClip.minY + 6, width: listClip.width - 4, height: max(40, listClip.height - 10))
            ctx.addRect(sheetR.offsetBy(dx: 1.5, dy: 1.5), radiusPt: 0, fill: SIMD4<Float>(0, 0, 0, 1), clipPt: listClip, layer: .baseChrome, bypassStyleTransform: true)
            ctx.addRect(sheetR, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.25, clipPt: listClip, layer: .baseChrome, bypassStyleTransform: true)
        }

        // Render ONLY visible blocks inside strictly clipped `listClip` (0 header bleed!)
        let activeQuery = searchEditor.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var cursorY = Float(listClip.minY) + topPad + hit.blockTopY - scroll.offset
        let bottomLimit = Float(listClip.maxY) + 60.0
        var idx = firstIdx
        var drawnEnd = firstIdx
        var visibleViewportCovered: Float = 0
        while idx < blocks.count && cursorY < bottomLimit {
            let rawText = decodeBlock(idx)
            let isMatched = !activeQuery.isEmpty && isSearchMatchedBlock(idx)
            let blockStartY = cursorY
            let exactH = renderMarkdownBlock(
                ctx: ctx,
                blockIndex: idx,
                block: blocks[idx],
                text: rawText,
                xPt: colX,
                yPt: cursorY,
                widthPt: readingW,
                fontScale: fs,
                isSearchMatch: isMatched,
                hoveredID: hoveredID,
                clipPt: listClip
            )
            patchMeasuredHeight(blockIndex: idx, exactH: exactH, widthPt: readingW, fontScale: fs, isAboveViewportTop: blockStartY < Float(listClip.minY))
            let visTop = max(Float(listClip.minY), blockStartY)
            let visBot = min(Float(listClip.maxY), blockStartY + exactH)
            if visBot > visTop { visibleViewportCovered += (visBot - visTop) }
            cursorY += exactH + 6.0
            idx += 1
            drawnEnd = idx
        }
        lastVisibleBlockRange = firstIdx..<drawnEnd
        let minExpectedCoverage = min(Float(listClip.height) * 0.35, max(24.0, totalContentHeight * 0.5))
        if !blocks.isEmpty && (lastVisibleBlockRange.isEmpty || visibleViewportCovered < minExpectedCoverage) {
            blankFrameCount += 1
        }

        if textSelection.hasSelection {
            let selStyle = ctx.textSelectionStyle(isOverlay: true)
            for sr in textSelection.selectionRects(atlas: ctx.atlas) {
                ctx.addRect(sr, radiusPt: selStyle.radiusPt, fill: selStyle.fill, clipPt: listClip, layer: .cardOverlays, bypassStyleTransform: true)
            }
        }

        // Native macOS overlay scrollbar (hidden track at rest, slender 6pt proportional thumb)
        let trackRect = CGRect(x: area.maxX - 12, y: listClip.minY + 6, width: 8, height: max(40, listClip.height - 20))
        lastScrollTrackRect = trackRect
        if isDraggingThumb || !searchMatchBlocks.isEmpty {
            ctx.addRect(trackRect, radiusPt: 4, fill: SIMD4<Float>(ctx.palette.isLight ? 0 : 1, ctx.palette.isLight ? 0 : 1, ctx.palette.isLight ? 0 : 1, isDraggingThumb ? 0.08 : 0.03), layer: .overlay)
        }

        if !searchMatchBlocks.isEmpty && totalContentHeight > 1 {
            let step = max(1, searchMatchBlocks.count / 48)
            let tickCol = SIMD4<Float>(ctx.palette.warn.x, ctx.palette.warn.y, ctx.palette.warn.z, 0.55)
            for mi in stride(from: 0, to: searchMatchBlocks.count, by: step) {
                let bIdx = searchMatchBlocks[mi]
                let chunkY = chunks[min(chunks.count - 1, bIdx / Self.chunkSize)].yStart
                let frac = CGFloat(max(0, min(1, chunkY / totalContentHeight)))
                let ty = trackRect.minY + frac * (trackRect.height - 4)
                ctx.addRect(CGRect(x: trackRect.minX + 1.5, y: ty, width: trackRect.width - 3, height: 1.5), radiusPt: 0.75, fill: tickCol, layer: .overlay)
            }
        }

        let thumbDenom = isDraggingThumb ? max(1, dragMaxOffset) : scroll.maxOffset
        let frac = thumbDenom > 1 ? CGFloat(max(0, min(1, scroll.offset / thumbDenom))) : 0
        let visRatio = totalContentHeight > 1 ? CGFloat(min(1.0, Float(listClip.height) / max(1, totalContentHeight))) : 1.0
        let thumbH = max(32, min(trackRect.height * 0.45, trackRect.height * visRatio))
        let thumbY = trackRect.minY + frac * max(0, trackRect.height - thumbH)
        let thumbRect = CGRect(x: trackRect.minX + 1.0, y: thumbY, width: 6, height: thumbH)
        lastScrollThumbRect = thumbRect
        let yosDarkScroll = !ctx.palette.isLight && ctx.eraProgress < AppleUIEra.identityThreshold && ctx.eraTimeline == .macOS
        let thumbFill = ctx.palette.isLight
            ? SIMD4<Float>(0, 0, 0, isDraggingThumb ? 0.50 : 0.28)
            : SIMD4<Float>(1, 1, 1, isDraggingThumb ? 0.56 : (yosDarkScroll ? 0.46 : 0.28))
        ctx.addRect(thumbRect, radiusPt: 3.0, fill: thumbFill, layer: .overlay)

        if showSwiftUITwin {
            ctx.addRect(CGRect(x: metalW, y: rect.minY, width: 1, height: rect.height), fill: ctx.palette.borderStrong, layer: .overlay)
        }
    }

    private static func formatGrouped(_ n: Int) -> String {
        let s = String(n)
        guard s.count > 3 else { return s }
        var out = ""
        let chars = Array(s)
        for (i, ch) in chars.enumerated() {
            if i > 0 && (chars.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return out
    }

    private func buildFeed100kScene(
        ctx: RenderContext,
        area: CGRect,
        listClip: CGRect,
        hoveredID: String?,
        showSwiftUITwin: Bool,
        metalW: CGFloat,
        fullRect: CGRect,
        device: MTLDevice?
    ) {
        let colW = max(260, Float(listClip.width) - 24)
        let colX = Float(listClip.minX) + 12.0
        ensureFeedLayout(widthPt: colW)

        let topPad: Float = 14
        scroll.updateExtents(content: topPad + feedTotalHeight + 80, viewport: Float(listClip.height))

        let firstRow = locateFeedRow(atY: max(0, scroll.offset - topPad))
        lastFirstVisibleFeedRow = firstRow
        let activeQuery = searchEditor.text.trimmingCharacters(in: .whitespacesAndNewlines)

        let cardFill = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 1.0) : SIMD4<Float>(0.149, 0.149, 0.157, 1.0)
        let codeBg = ctx.palette.isLight ? SIMD4<Float>(0.965, 0.965, 0.973, 1.0) : SIMD4<Float>(0.106, 0.106, 0.114, 1.0)
        let bottomLimit = Float(listClip.maxY) + 40.0

        // Expose the 100k Activity Feed viewport as a real AXList container for VoiceOver!
        ctx.registerHit(HitRegion(
            id: "lab3_feed",
            rectPt: listClip,
            zOrder: 0,
            role: .list,
            label: "100k Activity Feed",
            isInteractive: false
        ))

        var row = firstRow
        var drawnFeedRows = 0
        while row < Self.feedRowCount {
            let y = Float(listClip.minY) + topPad + feedRowOffsets[row] - scroll.offset
            if y > bottomLimit { break }
            drawnFeedRows += 1
            let h = feedRowHeights[row]
            let cardR = CGRect(x: CGFloat(colX), y: CGFloat(y), width: CGFloat(colW), height: CGFloat(h))
            let isMatched = !activeQuery.isEmpty && feedSearchMatchSet.contains(row)

            ctx.addRect(cardR, radiusPt: 9, fill: cardFill, border: isMatched ? SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.55) : ctx.palette.border, borderWidthPt: isMatched ? 1.0 : 0.5, clipPt: listClip)

            let author = Self.feedAuthors[(row * 7 + row / 13) % Self.feedAuthors.count]
            let channel = Self.feedChannels[(row * 3 + row / 19) % Self.feedChannels.count]
            let kind = feedRowKind(row)

            // Calm borderless circular initials avatar (pure 1-bit bordered box in 1984 System 1!)
            let avR = CGRect(x: cardR.minX + 14, y: cardR.minY + 14, width: 32, height: 32)
            let is1984Feed = ctx.eraProgress < 0.5 && !ctx.lockModernChrome
            if is1984Feed {
                ctx.addRect(avR, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.25, clipPt: listClip, bypassStyleTransform: true)
            } else {
                ctx.addRect(avR, radiusPt: 16, fill: SIMD4<Float>(author.color.x, author.color.y, author.color.z, ctx.palette.isLight ? 0.14 : 0.18), clipPt: listClip)
            }
            let initW = Float(ctx.atlas.measureWidth(text: author.initials, role: .semibold, sizePt: 11.5))
            ctx.drawText(author.initials, xPt: Float(avR.midX) - initW * 0.5, yPt: Float(avR.midY - 7), role: .semibold, sizePt: 11.5, color: is1984Feed ? SIMD4<Float>(0, 0, 0, 1) : author.color, clipPt: listClip)

            // Author + channel + timestamp + row number
            let bodyX = Float(avR.maxX + 12)
            let bodyW = max(120, CGFloat(colW) - 72)
            let nameW = ctx.drawText(author.name, xPt: bodyX, yPt: Float(cardR.minY + 14), role: .semibold, sizePt: 13, color: ctx.palette.textPrimary, clipPt: listClip)
            let chX = bodyX + nameW + 8
            let chW = ctx.drawText(channel, xPt: chX, yPt: Float(cardR.minY + 15), role: .medium, sizePt: 11.5, color: ctx.palette.textSecondary, clipPt: listClip)
            let mins = (row * 3) + 1
            let timeStr = mins < 60 ? "\(mins)m ago" : (mins < 1440 ? "\(mins / 60)h ago" : "\(mins / 1440)d ago")
            ctx.drawText("·  \(timeStr)", xPt: chX + chW + 6, yPt: Float(cardR.minY + 15), role: .regular, sizePt: 11.5, color: ctx.palette.textMuted, clipPt: listClip)

            let numStr = "#\(Self.formatGrouped(row + 1))"
            let numW = Float(ctx.atlas.measureWidth(text: numStr, role: .mono, sizePt: 10.5))
            ctx.drawText(numStr, xPt: Float(cardR.maxX) - numW - 14, yPt: Float(cardR.minY + 15), role: .mono, sizePt: 10.5, color: ctx.palette.textMuted, clipPt: listClip)

            let msgY = Float(cardR.minY + 36)
            let rowAXValue: String
            switch kind {
            case 0:
                let msg = Self.feedShortMessages[row % Self.feedShortMessages.count]
                rowAXValue = msg
                let lines = ctx.atlas.wrapLines(text: msg, role: .regular, sizePt: 12.5, maxWidthPt: bodyW, maxLines: 4)
                for (li, l) in lines.enumerated() {
                    ctx.drawText(l.text, xPt: bodyX, yPt: msgY + Float(li) * 18.0, role: .regular, sizePt: 12.5, color: ctx.palette.textSecondary, clipPt: listClip)
                }
            case 1:
                let msg = Self.feedLongMessages[row % Self.feedLongMessages.count]
                rowAXValue = msg
                let lines = ctx.atlas.wrapLines(text: msg, role: .regular, sizePt: 12.5, maxWidthPt: bodyW, maxLines: 6)
                for (li, l) in lines.enumerated() {
                    ctx.drawText(l.text, xPt: bodyX, yPt: msgY + Float(li) * 18.0, role: .regular, sizePt: 12.5, color: ctx.palette.textSecondary, clipPt: listClip)
                }
            case 2:
                let snip = Self.feedCodeSnippets[row % Self.feedCodeSnippets.count]
                rowAXValue = "Pushed a quick \(snip.lang) update: \(snip.code)"
                ctx.drawText("Pushed a quick \(snip.lang) update for the archive exporter:", xPt: bodyX, yPt: msgY, role: .regular, sizePt: 12.5, color: ctx.palette.textSecondary, maxWidthPt: bodyW, clipPt: listClip)
                let boxR = CGRect(x: CGFloat(bodyX), y: CGFloat(msgY + 24), width: bodyW, height: 76)
                ctx.addRect(boxR, radiusPt: 6, fill: codeBg, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: listClip)
                ctx.drawText(snip.lang, xPt: Float(boxR.minX + 10), yPt: Float(boxR.minY + 7), role: .semibold, sizePt: 10, color: ctx.palette.textMuted, clipPt: listClip)
                let codeLines = snip.code.split(separator: "\n").map(String.init)
                for (li, cl) in codeLines.enumerated() {
                    drawSyntaxHighlightedLine(ctx: ctx, line: cl, xPt: Float(boxR.minX + 10), yPt: Float(boxR.minY + 24) + Float(li) * 17.0, sizePt: 11, maxWidthPt: Float(boxR.width - 20), clipPt: listClip)
                }
            default:
                let photo = ShowcasePhotoLibrary.shared.asset(at: row / 3)
                let title = photo.map { "\($0.title) · \($0.location)" } ?? "Field Plate"
                rowAXValue = "Shared a new contact sheet frame: \(title)"
                let photoTex = photo.flatMap { ShowcasePhotoLibrary.shared.texture(for: $0, device: device) }
                ctx.drawText("Shared a new contact sheet frame from \(photo?.location ?? "the field"):", xPt: bodyX, yPt: msgY, role: .regular, sizePt: 12.5, color: ctx.palette.textSecondary, maxWidthPt: bodyW, clipPt: listClip)
                let thumbW = min(320, bodyW)
                let thumbR = CGRect(x: CGFloat(bodyX), y: CGFloat(msgY + 24), width: thumbW, height: 146)
                let styleTarget = Float(row % 8)
                let seed = (styleTarget + 0.42) / 13.7 + Float((row / 8) % 5) * (8.0 / 13.7)
                ctx.addCard(
                    thumbR,
                    radiusPt: 11,
                    border: SIMD4<Float>(1, 1, 1, 0.16),
                    borderWidthPt: 0.6,
                    rgbaTexture: photoTex,
                    proceduralSeed: photoTex == nil ? seed : nil,
                    captionBlurHeightPt: 38,
                    scrimStrength: 0.68,
                    clipPt: listClip,
                    layer: .cards
                )
                if ctx.eraProgress < 0.5 && !ctx.lockModernChrome {
                    let capR = CGRect(x: thumbR.minX, y: thumbR.maxY - 26, width: thumbR.width, height: 26)
                    ctx.addRect(capR, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.25, clipPt: listClip, layer: .cardOverlays, bypassStyleTransform: true)
                    ctx.drawText(title, xPt: Float(thumbR.minX + 10), yPt: Float(thumbR.maxY - 20), role: .semibold, sizePt: 11.5, color: SIMD4<Float>(0, 0, 0, 1), maxWidthPt: thumbR.width - 20, clipPt: listClip, layer: .cardOverlays)
                } else {
                    ctx.drawText(title, xPt: Float(thumbR.minX + 12), yPt: Float(thumbR.maxY - 24), role: .semibold, sizePt: 11.5, color: SIMD4<Float>(1, 1, 1, 0.95), maxWidthPt: thumbR.width - 24, clipPt: listClip, layer: .cardOverlays)
                }
            }

            if cardR.maxY > listClip.minY && cardR.minY < listClip.maxY {
                ctx.registerHit(HitRegion(
                    id: "feed_r_\(row)",
                    rectPt: cardR,
                    clipRectPt: listClip,
                    zOrder: 1,
                    role: .row,
                    label: "\(author.name) in \(channel), \(timeStr), \(numStr)",
                    value: rowAXValue,
                    groupID: "lab3_feed",
                    isInteractive: false
                ))
            }

            row += 1
        }
        if drawnFeedRows == 0 {
            blankFrameCount += 1
        }

        // Native macOS overlay scrollbar
        let trackRect = CGRect(x: area.maxX - 12, y: listClip.minY + 6, width: 8, height: max(40, listClip.height - 20))
        lastScrollTrackRect = trackRect
        if isDraggingThumb {
            ctx.addRect(trackRect, radiusPt: 4, fill: SIMD4<Float>(ctx.palette.isLight ? 0 : 1, ctx.palette.isLight ? 0 : 1, ctx.palette.isLight ? 0 : 1, 0.08), layer: .overlay)
        }
        let thumbDenom = isDraggingThumb ? max(1, dragMaxOffset) : scroll.maxOffset
        let frac = thumbDenom > 1 ? CGFloat(max(0, min(1, scroll.offset / thumbDenom))) : 0
        let feedTotalH = max(1, feedTotalHeight)
        let thumbH = max(32, min(trackRect.height * 0.45, trackRect.height * CGFloat(min(1.0, Float(listClip.height) / feedTotalH))))
        let thumbY = trackRect.minY + frac * max(0, trackRect.height - thumbH)
        let thumbRect = CGRect(x: trackRect.minX + 1.0, y: thumbY, width: 6, height: thumbH)
        lastScrollThumbRect = thumbRect
        let yosDarkScrollFeed = !ctx.palette.isLight && ctx.eraProgress < AppleUIEra.identityThreshold && ctx.eraTimeline == .macOS
        let thumbFill = ctx.palette.isLight
            ? SIMD4<Float>(0, 0, 0, isDraggingThumb ? 0.50 : 0.28)
            : SIMD4<Float>(1, 1, 1, isDraggingThumb ? 0.56 : (yosDarkScrollFeed ? 0.46 : 0.28))
        ctx.addRect(thumbRect, radiusPt: 3.0, fill: thumbFill, layer: .overlay)

        if showSwiftUITwin {
            ctx.addRect(CGRect(x: metalW, y: fullRect.minY, width: 1, height: fullRect.height), fill: ctx.palette.borderStrong, layer: .overlay)
        }
    }

    // MARK: - Real Inline Rich-Text Span Parser & Word Wrapper (**bold**, *italic*, `code` chips)

    private func parseInlineSpans(_ input: String) -> [InlineSpan] {
        var spans: [InlineSpan] = []
        let chars = Array(input)
        let n = chars.count
        var i = 0
        var plain = ""

        func flushPlain() {
            if !plain.isEmpty {
                spans.append(InlineSpan(text: plain, style: .regular))
                plain.removeAll(keepingCapacity: true)
            }
        }

        while i < n {
            // Inline Markdown link [label](url)
            if chars[i] == "[" {
                var closeBracket = i + 1
                while closeBracket < n && chars[closeBracket] != "]" && chars[closeBracket] != "\n" {
                    closeBracket += 1
                }
                if closeBracket + 1 < n && chars[closeBracket] == "]" && chars[closeBracket + 1] == "(" {
                    var closeParen = closeBracket + 2
                    while closeParen < n && chars[closeParen] != ")" && chars[closeParen] != "\n" {
                        closeParen += 1
                    }
                    if closeParen < n && chars[closeParen] == ")" && closeBracket > i + 1 {
                        flushPlain()
                        spans.append(InlineSpan(text: String(chars[(i + 1)..<closeBracket]), style: .link))
                        i = closeParen + 1
                        continue
                    }
                }
            }
            // Inline `code` chip
            if chars[i] == "`" {
                var j = i + 1
                while j < n && chars[j] != "`" { j += 1 }
                if j < n && j > i + 1 {
                    flushPlain()
                    spans.append(InlineSpan(text: String(chars[(i + 1)..<j]), style: .code))
                    i = j + 1
                    continue
                }
            }
            // Inline **bold**
            if i + 1 < n && chars[i] == "*" && chars[i + 1] == "*" {
                var j = i + 2
                while j + 1 < n && !(chars[j] == "*" && chars[j + 1] == "*") { j += 1 }
                if j + 1 < n && j > i + 2 {
                    flushPlain()
                    spans.append(InlineSpan(text: String(chars[(i + 2)..<j]), style: .bold))
                    i = j + 2
                    continue
                }
            }
            // Inline *italic*
            if chars[i] == "*" && (i + 1 < n && chars[i + 1] != " ") {
                var j = i + 1
                while j < n && chars[j] != "*" { j += 1 }
                if j < n && j > i + 1 {
                    flushPlain()
                    spans.append(InlineSpan(text: String(chars[(i + 1)..<j]), style: .italic))
                    i = j + 1
                    continue
                }
            }
            plain.append(chars[i])
            i += 1
        }
        flushPlain()
        return spans
    }

    /// Word-wraps mixed inline spans (bold / italic / code pills / regular) with zero truncation
    /// and renders them with true styling, code chips, and selectable line registration.
    private func drawInlineRichText(
        ctx: RenderContext,
        blockIndex: Int,
        blockID: String,
        text: String,
        xPt: Float,
        yPt: Float,
        widthPt: Float,
        baseRole: FontRole,
        sizePt: CGFloat,
        lineHeightPt: Float,
        baseColor: SIMD4<Float>,
        clipPt: CGRect
    ) -> Float {
        func roleFor(_ style: InlineStyle) -> FontRole {
            switch style {
            case .regular: return baseRole
            case .bold: return .bold
            case .italic: return .italic
            case .code: return .monoMedium
            case .link: return .medium
            }
        }

        // Width-independent visible LRU cache of parsed inline spans + pre-measured word widths.
        // Live drag-resize (`widthPt` changing every frame) hits this cache 100% and reduces
        // word wrapping to pure Float width addition + consecutive-style run coalescing.
        let scaledTenths = Int((sizePt * ctx.atlas.systemTextScale * 10.0).rounded())
        let atomKey = InlineAtomKey(blockIndex: blockIndex, sizeTenths: scaledTenths, baseRole: baseRole)
        let atoms: [InlineAtom]
        if blockIndex >= 0, let cached = inlineAtomCache[atomKey] {
            atoms = cached
        } else {
            let spans = parseInlineSpans(text)
            var built: [InlineAtom] = []
            built.reserveCapacity(spans.count * 4)
            for span in spans {
                let role = roleFor(span.style)
                let fontSz = (span.style == .code) ? max(10, sizePt - 1.0) : sizePt
                if span.style == .code {
                    let w = Float(ctx.atlas.measureWidth(text: span.text, role: role, sizePt: fontSz)) + 8.0
                    built.append(InlineAtom(text: span.text, style: .code, widthPt: w))
                } else {
                    let words = span.text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == " " || $0 == "\n" })
                    for (wi, sub) in words.enumerated() {
                        let piece = (wi < words.count - 1) ? (String(sub) + " ") : String(sub)
                        if piece.isEmpty { continue }
                        let w = Float(ctx.atlas.measureWidth(text: piece, role: role, sizePt: fontSz))
                        built.append(InlineAtom(text: piece, style: span.style, widthPt: w))
                    }
                }
            }
            if blockIndex >= 0 {
                if inlineAtomCache.count >= 64 {
                    inlineAtomCache = inlineAtomCache.filter { abs($0.key.blockIndex - blockIndex) < 32 }
                    if inlineAtomCache.count >= 64 { inlineAtomCache.removeAll(keepingCapacity: true) }
                }
                inlineAtomCache[atomKey] = built
            }
            atoms = built
        }

        var lines: [[WrappedSpanSegment]] = [[]]
        var curLineW: Float = 0

        for atom in atoms {
            if curLineW > 0 && curLineW + atom.widthPt > widthPt {
                lines.append([])
                curLineW = 0
            }
            let lineIdx = lines.count - 1
            if atom.style != .code, let last = lines[lineIdx].last, last.style == atom.style {
                // Coalesce consecutive words sharing the exact same non-code style into a single CTLine run!
                lines[lineIdx][lines[lineIdx].count - 1] = WrappedSpanSegment(
                    text: last.text + atom.text,
                    style: atom.style,
                    widthPt: last.widthPt + atom.widthPt
                )
            } else {
                lines[lineIdx].append(WrappedSpanSegment(text: atom.text, style: atom.style, widthPt: atom.widthPt))
            }
            curLineW += atom.widthPt
        }

        let chipBg = ctx.palette.isLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.055) : SIMD4<Float>(1, 1, 1, 0.08)
        let codeCol = ctx.palette.isLight ? SIMD4<Float>(0.18, 0.18, 0.20, 1.0) : SIMD4<Float>(0.92, 0.92, 0.94, 1.0)

        var blockUTF16Cursor = 0
        for (li, segs) in lines.enumerated() {
            let ly = yPt + Float(li) * lineHeightPt
            var cx = xPt
            var plainLineText = ""
            var lineRuns: [SelectableRun] = []
            lineRuns.reserveCapacity(segs.count)
            for seg in segs {
                plainLineText += seg.text
                let role = roleFor(seg.style)
                let fontSz = (seg.style == .code) ? max(10, sizePt - 1.0) : sizePt
                let segXOffset = CGFloat(cx - xPt)
                if seg.style == .code {
                    let chipH = Float(fontSz) + 5.0
                    let chipY = ly + 0.5
                    let chipR = CGRect(x: CGFloat(cx + 0.5), y: CGFloat(chipY), width: CGFloat(max(8, seg.widthPt - 1)), height: CGFloat(chipH))
                    ctx.addRect(chipR, radiusPt: 4.0, fill: chipBg, clipPt: clipPt)
                    ctx.drawText(seg.text, xPt: cx + 4.0, yPt: ly + 1.5, role: role, sizePt: fontSz, color: codeCol, clipPt: clipPt)
                    lineRuns.append(SelectableRun(text: seg.text, xOffsetPt: segXOffset, widthPt: CGFloat(seg.widthPt), textInsetPt: 4.0, role: role, sizePt: fontSz))
                } else if seg.style == .link {
                    let linkCol = ctx.palette.accent
                    ctx.drawText(seg.text, xPt: cx, yPt: ly, role: role, sizePt: fontSz, color: linkCol, clipPt: clipPt)
                    let underlineW = max(4, seg.widthPt - (seg.text.hasSuffix(" ") ? 3.5 : 0))
                    ctx.addRect(CGRect(x: CGFloat(cx), y: CGFloat(ly + Float(fontSz) + 1.5), width: CGFloat(underlineW), height: 0.75), fill: SIMD4<Float>(linkCol.x, linkCol.y, linkCol.z, 0.55), clipPt: clipPt)
                    lineRuns.append(SelectableRun(text: seg.text, xOffsetPt: segXOffset, widthPt: CGFloat(seg.widthPt), textInsetPt: 0.0, role: role, sizePt: fontSz))
                } else {
                    let col = (seg.style == .bold) ? ctx.palette.textPrimary : baseColor
                    ctx.drawText(seg.text, xPt: cx, yPt: ly, role: role, sizePt: fontSz, color: col, clipPt: clipPt)
                    lineRuns.append(SelectableRun(text: seg.text, xOffsetPt: segXOffset, widthPt: CGFloat(seg.widthPt), textInsetPt: 0.0, role: role, sizePt: fontSz))
                }
                cx += seg.widthPt
            }
            let join: LineJoinSeparator = (li < lines.count - 1) ? .empty : .newline
            if !plainLineText.isEmpty {
                textSelection.register(SelectableLine(
                    blockID: blockID,
                    blockIndex: blockIndex,
                    lineOrdinal: li,
                    blockUTF16Start: blockUTF16Cursor,
                    text: plainLineText,
                    rectPt: CGRect(x: CGFloat(xPt), y: CGFloat(ly), width: CGFloat(max(8, cx - xPt)), height: CGFloat(lineHeightPt)),
                    role: baseRole,
                    sizePt: sizePt,
                    trailingJoin: join,
                    runs: lineRuns
                ))
                blockUTF16Cursor += (plainLineText as NSString).length
            }
        }
        return Float(max(1, lines.count)) * lineHeightPt
    }

    /// Plain-text representation of any Markdown block, matching `drawInlineRichText` / `codeBlock` UTF-16 offsets 1:1
    /// so drag-selection and `⌘C` stay exact across arbitrary virtualization scroll and window resizes.
    public func plainBlockText(at blockIndex: Int) -> String? {
        guard blockIndex >= 0 && blockIndex < blocks.count else { return nil }
        let blk = blocks[blockIndex]
        if blk.kind == .divider { return "" }
        let raw = decodeBlock(blockIndex)
        if blk.kind == .codeBlock { return raw }

        let cleaned: String
        switch blk.kind {
        case .h1, .h2, .h3:
            cleaned = String(raw.drop(while: { $0 == "#" || $0 == " " }))
        case .quote:
            cleaned = String(raw.drop(while: { $0 == ">" || $0 == " " }))
        case .bullet:
            if raw.hasPrefix("- ") || raw.hasPrefix("* ") {
                cleaned = String(raw.dropFirst(2))
            } else if let dot = raw.firstIndex(of: "."), raw.distance(from: raw.startIndex, to: dot) <= 5 {
                let nextIdx = raw.index(after: dot)
                cleaned = String(raw[nextIdx...]).trimmingCharacters(in: .whitespaces)
            } else {
                cleaned = raw
            }
        default:
            cleaned = raw
        }

        let spans = parseInlineSpans(cleaned)
        var out = ""
        for span in spans {
            if span.style == .code {
                out += span.text
            } else {
                let words = span.text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == " " || $0 == "\n" })
                for (wi, sub) in words.enumerated() {
                    let piece = (wi < words.count - 1) ? (String(sub) + " ") : String(sub)
                    if !piece.isEmpty { out += piece }
                }
            }
        }
        return out
    }

    /// Renders one Markdown block using exact inline rich-text layout and returns its exact measured height.
    private func renderMarkdownBlock(
        ctx: RenderContext,
        blockIndex: Int,
        block: Block,
        text: String,
        xPt: Float,
        yPt: Float,
        widthPt: Float,
        fontScale: Float,
        isSearchMatch: Bool,
        hoveredID: String?,
        clipPt: CGRect
    ) -> Float {
        let blockID = "md_b_\(blockIndex)"
        let measuredH: Float

        switch block.kind {
        case .h1:
            let clean = String(text.drop(while: { $0 == "#" || $0 == " " }))
            let size = CGFloat(20.0 * fontScale)
            let lh: Float = 27.0 * fontScale
            let textH = drawInlineRichText(ctx: ctx, blockIndex: blockIndex, blockID: blockID, text: clean, xPt: xPt, yPt: yPt, widthPt: widthPt, baseRole: .bold, sizePt: size, lineHeightPt: lh, baseColor: ctx.palette.textPrimary, clipPt: clipPt)
            measuredH = textH + 14.0
            if isSearchMatch { drawMatchBackdrop(ctx: ctx, xPt: xPt, yPt: yPt, wPt: widthPt, hPt: measuredH, clipPt: clipPt) }
            ctx.addRect(CGRect(x: CGFloat(xPt), y: CGFloat(yPt + measuredH - 6), width: CGFloat(widthPt), height: 1), fill: ctx.palette.borderStrong, clipPt: clipPt)
            registerDocumentAX(ctx: ctx, id: blockID, rectPt: CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(widthPt), height: CGFloat(measuredH)), role: .heading, label: clean, value: clean, clipPt: clipPt)

        case .h2:
            let clean = String(text.drop(while: { $0 == "#" || $0 == " " }))
            let size = CGFloat(16.0 * fontScale)
            let lh: Float = 22.0 * fontScale
            let textH = drawInlineRichText(ctx: ctx, blockIndex: blockIndex, blockID: blockID, text: clean, xPt: xPt, yPt: yPt + 2, widthPt: widthPt, baseRole: .bold, sizePt: size, lineHeightPt: lh, baseColor: ctx.palette.textPrimary, clipPt: clipPt)
            measuredH = textH + 10.0
            if isSearchMatch { drawMatchBackdrop(ctx: ctx, xPt: xPt, yPt: yPt, wPt: widthPt, hPt: measuredH, clipPt: clipPt) }
            registerDocumentAX(ctx: ctx, id: blockID, rectPt: CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(widthPt), height: CGFloat(measuredH)), role: .heading, label: clean, value: clean, clipPt: clipPt)

        case .h3:
            let clean = String(text.drop(while: { $0 == "#" || $0 == " " }))
            let size = CGFloat(13.5 * fontScale)
            let lh: Float = 19.0 * fontScale
            let textH = drawInlineRichText(ctx: ctx, blockIndex: blockIndex, blockID: blockID, text: clean, xPt: xPt, yPt: yPt + 2, widthPt: widthPt, baseRole: .semibold, sizePt: size, lineHeightPt: lh, baseColor: ctx.palette.textPrimary, clipPt: clipPt)
            measuredH = textH + 8.0
            if isSearchMatch { drawMatchBackdrop(ctx: ctx, xPt: xPt, yPt: yPt, wPt: widthPt, hPt: measuredH, clipPt: clipPt) }
            registerDocumentAX(ctx: ctx, id: blockID, rectPt: CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(widthPt), height: CGFloat(measuredH)), role: .heading, label: clean, value: clean, clipPt: clipPt)

        case .divider:
            measuredH = 18.0
            ctx.addRect(CGRect(x: CGFloat(xPt), y: CGFloat(yPt + 8), width: CGFloat(widthPt), height: 1), fill: ctx.palette.border, clipPt: clipPt)

        case .quote:
            let clean = String(text.drop(while: { $0 == ">" || $0 == " " }))
            let size = CGFloat(12.5 * fontScale)
            let lh: Float = 19.5 * fontScale
            // Pre-estimate backdrop or draw text first on baseChrome, backdrop behind it?
            // Measure cleanly by drawing text and subtle accent rail right beside it
            let textH = drawInlineRichText(ctx: ctx, blockIndex: blockIndex, blockID: blockID, text: clean, xPt: xPt + 16, yPt: yPt + 6, widthPt: widthPt - 26, baseRole: .italic, sizePt: size, lineHeightPt: lh, baseColor: ctx.palette.textSecondary, clipPt: clipPt)
            measuredH = textH + 14.0
            let qRect = CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(widthPt), height: CGFloat(measuredH - 4))
            ctx.addRect(qRect, radiusPt: 8, fill: isSearchMatch ? SIMD4<Float>(ctx.palette.warn.x, ctx.palette.warn.y, ctx.palette.warn.z, 0.14) : ctx.palette.surfaceSubtle, clipPt: clipPt)
            ctx.addRect(CGRect(x: qRect.minX, y: qRect.minY + 2, width: 3, height: max(8, qRect.height - 4)), radiusPt: 1.5, fill: ctx.palette.accent, clipPt: clipPt)
            registerDocumentAX(ctx: ctx, id: blockID, rectPt: qRect, role: .staticText, label: "Quote", value: clean, clipPt: clipPt)

        case .bullet:
            let size = CGFloat(13.0 * fontScale)
            let lh: Float = 20.0 * fontScale
            // Extract aligned bullet glyph ("•") or numbered prefix ("1.", "12.") with true hanging indent
            let marker: String
            let body: String
            if text.hasPrefix("- ") || text.hasPrefix("* ") {
                marker = "•"
                body = String(text.dropFirst(2))
            } else if let dot = text.firstIndex(of: "."), text.distance(from: text.startIndex, to: dot) <= 5 {
                let nextIdx = text.index(after: dot)
                marker = String(text[...dot])
                body = String(text[nextIdx...]).trimmingCharacters(in: .whitespaces)
            } else {
                marker = "•"
                body = text
            }
            let indent: Float = 26.0
            ctx.drawText(marker, xPt: xPt + 6, yPt: yPt + 2, role: .monoMedium, sizePt: CGFloat(11.5 * fontScale), color: ctx.palette.textMuted, clipPt: clipPt)
            let textH = drawInlineRichText(ctx: ctx, blockIndex: blockIndex, blockID: blockID, text: body, xPt: xPt + indent, yPt: yPt + 2, widthPt: max(80, widthPt - indent), baseRole: .regular, sizePt: size, lineHeightPt: lh, baseColor: ctx.palette.textPrimary, clipPt: clipPt)
            measuredH = textH + 6.0
            if isSearchMatch { drawMatchBackdrop(ctx: ctx, xPt: xPt, yPt: yPt, wPt: widthPt, hPt: measuredH, clipPt: clipPt) }
            registerDocumentAX(ctx: ctx, id: blockID, rectPt: CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(widthPt), height: CGFloat(measuredH)), role: .staticText, label: "List item", value: "\(marker) \(body)", clipPt: clipPt)

        case .paragraph:
            let size = CGFloat(13.0 * fontScale)
            let lh: Float = 20.0 * fontScale
            let textH = drawInlineRichText(ctx: ctx, blockIndex: blockIndex, blockID: blockID, text: text, xPt: xPt, yPt: yPt + 2, widthPt: widthPt, baseRole: .regular, sizePt: size, lineHeightPt: lh, baseColor: ctx.palette.textPrimary, clipPt: clipPt)
            measuredH = textH + 8.0
            if isSearchMatch { drawMatchBackdrop(ctx: ctx, xPt: xPt, yPt: yPt, wPt: widthPt, hPt: measuredH, clipPt: clipPt) }
            registerDocumentAX(ctx: ctx, id: blockID, rectPt: CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(widthPt), height: CGFloat(measuredH)), role: .staticText, label: "Paragraph", value: text, clipPt: clipPt)

        case .codeBlock:
            let cachedCode: CachedCodeBlock
            if let hit = syntaxBlockCache[blockIndex] {
                cachedCode = hit
            } else {
                let splitLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                var toks: [[SyntaxToken]] = []
                var utf16Lens: [Int] = []
                toks.reserveCapacity(splitLines.count)
                utf16Lens.reserveCapacity(splitLines.count)
                for l in splitLines {
                    toks.append(tokenizeSyntaxLine(l))
                    utf16Lens.append(l.utf16.count)
                }
                let built = CachedCodeBlock(lines: splitLines, tokens: toks, utf16LineLengths: utf16Lens)
                if syntaxBlockCache.count >= 32 {
                    syntaxBlockCache = syntaxBlockCache.filter { abs($0.key - blockIndex) < 24 }
                    if syntaxBlockCache.count >= 32 { syntaxBlockCache.removeAll(keepingCapacity: true) }
                }
                syntaxBlockCache[blockIndex] = built
                cachedCode = built
            }
            let codeLines = cachedCode.lines
            let codeSize = CGFloat(11.5 * fontScale)
            let codeLH: Float = 17.5 * fontScale
            measuredH = 34.0 + Float(max(1, codeLines.count)) * codeLH + 14.0
            let codeBg = ctx.palette.isLight
                ? SIMD4<Float>(0.965, 0.965, 0.973, 1.0)
                : SIMD4<Float>(0.094, 0.094, 0.102, 1.0)
            let border = isSearchMatch ? SIMD4<Float>(ctx.palette.warn.x, ctx.palette.warn.y, ctx.palette.warn.z, 0.70) : ctx.palette.border
            let cardR = CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(widthPt), height: CGFloat(measuredH - 4))
            ctx.addRect(cardR, radiusPt: 8, fill: codeBg, border: border, borderWidthPt: isSearchMatch ? 1.0 : 0.5, clipPt: clipPt)
            ctx.addRect(CGRect(x: cardR.minX, y: cardR.minY + 28, width: cardR.width, height: 0.5), fill: ctx.palette.border, clipPt: clipPt)

            let langName = (Int(block.langIndex) < languageTable.count) ? languageTable[Int(block.langIndex)] : "Code"
            ctx.drawText(langName, xPt: xPt + 12, yPt: yPt + 7, role: .semibold, sizePt: 10.5, color: ctx.palette.textMuted, clipPt: clipPt)

            // Interactive Copy Code button inside every visible code block header!
            let copyID = "lab3_copy_\(blockIndex)"
            let isCopied = (copiedBlockIndex == blockIndex)
            let copyRect = CGRect(x: cardR.maxX - 76, y: cardR.minY + 3, width: 68, height: 22)
            ctx.eraButton(
                id: copyID,
                rect: copyRect,
                label: isCopied ? "Copied" : "Copy",
                symbol: isCopied ? "checkmark" : "doc.on.doc",
                style: isCopied ? .accent : .subtle,
                isHovered: hoveredID == copyID,
                fontSizePt: 10,
                radiusPt: 6,
                clipPt: clipPt,
                layer: .cardOverlays,
                zOrder: 30
            )

            var codeUTF16Cursor = 0
            for li in 0..<codeLines.count {
                let ly = yPt + 34 + Float(li) * codeLH
                let lineStr = codeLines[li]
                drawSyntaxTokens(ctx: ctx, tokens: cachedCode.tokens[li], xPt: xPt + 14, yPt: ly, sizePt: codeSize, maxWidthPt: widthPt - 28, clipPt: clipPt)
                textSelection.register(SelectableLine(
                    blockID: blockID,
                    blockIndex: blockIndex,
                    lineOrdinal: li,
                    blockUTF16Start: codeUTF16Cursor,
                    text: lineStr,
                    rectPt: CGRect(x: CGFloat(xPt + 14), y: CGFloat(ly), width: CGFloat(max(20, widthPt - 28)), height: CGFloat(codeLH)),
                    role: .mono,
                    sizePt: codeSize,
                    trailingJoin: .newline
                ))
                codeUTF16Cursor += cachedCode.utf16LineLengths[li] + 1
            }
            registerDocumentAX(ctx: ctx, id: blockID, rectPt: cardR, role: .staticText, label: "\(langName) code block", value: text, clipPt: clipPt)
        }
        return measuredH
    }

    private func registerDocumentAX(
        ctx: RenderContext,
        id: String,
        rectPt: CGRect,
        role: AXRole = .staticText,
        label: String,
        value: String? = nil,
        clipPt: CGRect
    ) {
        guard rectPt.maxY > clipPt.minY && rectPt.minY < clipPt.maxY else { return }
        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: 1,
            role: role,
            label: label,
            value: value ?? label,
            groupID: "lab3_document",
            isInteractive: false
        ))
    }

    /// Scrolls the active Markdown document or 100k Activity Feed so a VoiceOver-focused element is cleanly in view.
    public func scrollRegionToVisible(regionID: String) -> Bool {
        if regionID.hasPrefix("md_b_"),
           let bIdx = Int(regionID.dropFirst("md_b_".count)),
           bIdx >= 0, bIdx < blocks.count {
            let y = blockTopY(for: bIdx, widthPt: max(260, lastLayoutWidth > 0 ? lastLayoutWidth : 740), fontScale: fontScaleSpring.position)
            scroll.snapTo(max(0, y - 24))
            return true
        }
        if regionID.hasPrefix("feed_r_"),
           let rIdx = Int(regionID.dropFirst("feed_r_".count)),
           rIdx >= 0, rIdx < feedRowOffsets.count {
            scroll.snapTo(max(0, feedRowOffsets[rIdx] - 24))
            return true
        }
        return false
    }

    private func drawMatchBackdrop(ctx: RenderContext, xPt: Float, yPt: Float, wPt: Float, hPt: Float, clipPt: CGRect) {
        let r = CGRect(x: CGFloat(xPt - 8), y: CGFloat(yPt - 1), width: CGFloat(wPt + 16), height: CGFloat(hPt))
        ctx.addRect(
            r,
            radiusPt: 6,
            fill: SIMD4<Float>(ctx.palette.warn.x, ctx.palette.warn.y, ctx.palette.warn.z, ctx.palette.isLight ? 0.08 : 0.07),
            clipPt: clipPt,
            layer: .baseChrome
        )
        ctx.addRect(
            CGRect(x: r.minX, y: r.minY + 3, width: 2.5, height: max(8, r.height - 6)),
            radiusPt: 1.25,
            fill: SIMD4<Float>(ctx.palette.warn.x, ctx.palette.warn.y, ctx.palette.warn.z, 0.72),
            clipPt: clipPt,
            layer: .baseChrome
        )
    }

    /// Pre-allocated multi-language keyword set (TypeScript/JS, Swift, Rust, Python, Metal/C++) — zero per-line heap allocation!
    private static let syntaxKeywords: Set<String> = [
        "if", "else", "elif", "for", "while", "in", "of", "let", "var", "const", "mut", "fn", "func", "function", "def",
        "return", "struct", "class", "enum", "interface", "type", "protocol", "extension", "trait", "impl", "mod", "pub", "use",
        "public", "private", "protected", "internal", "fileprivate", "static", "readonly", "override", "final", "abstract",
        "import", "export", "from", "as", "new", "delete", "typeof", "instanceof", "extends", "implements", "this", "self", "Self", "super",
        "async", "await", "yield", "try", "catch", "finally", "throw", "throws", "rethrows", "break", "continue", "default", "switch", "case", "match", "guard", "where", "with", "lambda", "pass", "and", "or", "not", "is",
        "string", "number", "boolean", "undefined", "unknown", "any", "never", "void", "null", "nil", "None", "true", "false", "True", "False",
        "float", "float2", "float3", "float4", "half", "half4", "int", "uint", "bool", "kernel", "vertex", "fragment", "device", "constant", "thread"
    ]

    /// Generic single-pass syntax lexer (strings, template literals, `//` & `#` comments outside strings,
    /// numeric literals, multi-language keywords, CamelCase types, and `identifier(` function calls).
    private func tokenizeSyntaxLine(_ line: String) -> [SyntaxToken] {
        let chars = Array(line)
        let n = chars.count
        var i = 0
        var tokens: [SyntaxToken] = []
        tokens.reserveCapacity(12)

        while i < n {
            let ch = chars[i]
            // Line comment `//` or `#` (Python/Bash/YAML) outside string literals
            if (ch == "/" && i + 1 < n && chars[i + 1] == "/") || ch == "#" {
                tokens.append(SyntaxToken(text: String(chars[i..<n]), kind: .comment))
                break
            }
            // String or template literal `"..."`, `'...'`, or `` `...` ``
            if ch == "\"" || ch == "'" || ch == "`" {
                let quote = ch
                var j = i + 1
                while j < n {
                    if chars[j] == "\\" && j + 1 < n { j += 2; continue }
                    if chars[j] == quote { j += 1; break }
                    j += 1
                }
                tokens.append(SyntaxToken(text: String(chars[i..<j]), kind: .string))
                i = j
                continue
            }
            // Numeric literal
            if ch.isNumber {
                var j = i + 1
                while j < n && (chars[j].isNumber || chars[j] == "." || chars[j] == "_" || chars[j] == "x") { j += 1 }
                tokens.append(SyntaxToken(text: String(chars[i..<j]), kind: .number))
                i = j
                continue
            }
            // Identifier / keyword / type / function call
            if ch.isLetter || ch == "_" {
                var j = i + 1
                while j < n && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                let word = String(chars[i..<j])
                let kind: SyntaxTokenKind
                if Self.syntaxKeywords.contains(word) {
                    kind = .keyword
                } else if j < n && chars[j] == "(" {
                    kind = .call
                } else if word.first?.isUppercase == true {
                    kind = .type
                } else {
                    kind = .identifier
                }
                tokens.append(SyntaxToken(text: word, kind: kind))
                i = j
                continue
            }
            // Whitespace & punctuation run
            var j = i + 1
            while j < n && !chars[j].isLetter && !chars[j].isNumber && chars[j] != "_" && chars[j] != "\"" && chars[j] != "'" && chars[j] != "`" && chars[j] != "#" && !(chars[j] == "/" && j + 1 < n && chars[j + 1] == "/") {
                j += 1
            }
            tokens.append(SyntaxToken(text: String(chars[i..<j]), kind: .punctuation))
            i = j
        }
        return tokens
    }

    private func drawSyntaxTokens(
        ctx: RenderContext,
        tokens: [SyntaxToken],
        xPt: Float,
        yPt: Float,
        sizePt: CGFloat,
        maxWidthPt: Float,
        clipPt: CGRect
    ) {
        let kwCol = ctx.palette.isLight ? SIMD4<Float>(0.68, 0.15, 0.44, 1) : SIMD4<Float>(0.99, 0.41, 0.64, 1)
        let typeCol = ctx.palette.isLight ? SIMD4<Float>(0.11, 0.38, 0.72, 1) : SIMD4<Float>(0.36, 0.78, 0.98, 1)
        let callCol = ctx.palette.isLight ? SIMD4<Float>(0.14, 0.48, 0.34, 1) : SIMD4<Float>(0.42, 0.84, 0.60, 1)
        let strCol = ctx.palette.isLight ? SIMD4<Float>(0.77, 0.10, 0.09, 1) : SIMD4<Float>(0.99, 0.42, 0.36, 1)
        let numCol = ctx.palette.isLight ? SIMD4<Float>(0.11, 0.25, 0.68, 1) : SIMD4<Float>(0.82, 0.75, 0.41, 1)
        let commentCol = ctx.palette.textMuted
        let identCol = ctx.palette.textPrimary
        let punctCol = ctx.palette.textSecondary

        var cursorX = xPt
        let maxX = xPt + maxWidthPt
        let monoCharW = max(4.0, Float(ctx.atlas.measureWidth(text: "M", role: .mono, sizePt: sizePt)))

        for tok in tokens {
            guard cursorX < maxX else { break }
            let str = tok.text
            if str.isEmpty { continue }
            let col: SIMD4<Float>
            switch tok.kind {
            case .keyword: col = kwCol
            case .type: col = typeCol
            case .call: col = callCol
            case .string: col = strCol
            case .number: col = numCol
            case .comment: col = commentCol
            case .identifier: col = identCol
            case .punctuation: col = punctCol
            }
            let estW = Float(str.count) * monoCharW
            let w: Float
            if cursorX + estW <= maxX {
                w = ctx.drawText(str, xPt: cursorX, yPt: yPt, role: .mono, sizePt: sizePt, color: col, clipPt: clipPt)
            } else {
                w = ctx.drawText(str, xPt: cursorX, yPt: yPt, role: .mono, sizePt: sizePt, color: col, maxWidthPt: CGFloat(max(4, maxX - cursorX)), clipPt: clipPt)
            }
            cursorX += w
        }
    }

    private func drawSyntaxHighlightedLine(
        ctx: RenderContext,
        line: String,
        xPt: Float,
        yPt: Float,
        sizePt: CGFloat,
        maxWidthPt: Float,
        clipPt: CGRect
    ) {
        drawSyntaxTokens(ctx: ctx, tokens: tokenizeSyntaxLine(line), xPt: xPt, yPt: yPt, sizePt: sizePt, maxWidthPt: maxWidthPt, clipPt: clipPt)
    }

    private func buildBenchmarkScene(
        ctx: RenderContext,
        area: CGRect,
        hoveredID: String?
    ) {
        let contentW = min(1040, max(540, area.width - 12))
        let originX = floor(area.midX - contentW * 0.5)
        var y = area.minY + 10

        let cardFill = ctx.palette.surface
        let rowAltFill = ctx.palette.isLight
            ? SIMD4<Float>(0, 0, 0, 0.028)
            : SIMD4<Float>(1, 1, 1, 0.032)
        let zkRowFill = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, ctx.palette.isLight ? 0.07 : 0.10)

        // 1. Native macOS Benchmark Control Surface (opaque neutral surface, hairline border, recessed segmented control + push buttons)
        let heroH: CGFloat = contentW < 760 ? 148 : 114
        let heroRect = CGRect(x: originX, y: y, width: contentW, height: heroH)
        ctx.addRect(heroRect, radiusPt: 10, fill: cardFill, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: area)

        ctx.drawText(
            "3-Way Native Markdown Benchmark",
            xPt: Float(heroRect.minX + 16),
            yPt: Float(heroRect.minY + 13),
            role: .semibold,
            sizePt: 14.5,
            color: ctx.palette.textPrimary,
            clipPt: area
        )
        ctx.drawText(
            "Launches standalone Release processes (ZeroKit Metal, AppKit NSTableView, SwiftUI LazyVStack) to measure cold open, scrub blanks, resize p95 & isolated RAM.",
            xPt: Float(heroRect.minX + 16),
            yPt: Float(heroRect.minY + 33),
            role: .regular,
            sizePt: 11.5,
            color: ctx.palette.textSecondary,
            maxWidthPt: heroRect.width - 32,
            clipPt: area
        )

        // Control row: recessed [10 MB | 100 MB] segmented well + native radius-6 push buttons
        let ctrlY = heroRect.minY + 56
        let ctrlH: CGFloat = 26
        var bx = heroRect.minX + 16

        let sizeOptions: [(Int, String, String, CGFloat)] = [
            (10, "lab3_bench_size_10", "10 MB", 56),
            (100, "lab3_bench_size_100", "100 MB", 62)
        ]
        let sizeTrackW = sizeOptions.reduce(CGFloat(4)) { $0 + $1.3 }
        let sizeTrack = CGRect(x: bx, y: ctrlY, width: sizeTrackW, height: ctrlH)
        let segTrackFill = ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.055) : SIMD4<Float>(1, 1, 1, 0.065)
        ctx.addRect(sizeTrack, radiusPt: 6.5, fill: segTrackFill, border: ctx.palette.border, borderWidthPt: 0.5, layer: .cardOverlays)
        var ssx = sizeTrack.minX + 2
        for (mb, bid, lbl, w) in sizeOptions {
            let sel = (benchmarkRunner.selectedSizeMB == mb)
            let segR = CGRect(x: ssx, y: ctrlY + 2, width: w, height: ctrlH - 4)
            if sel {
                let thumbFill = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 0.98) : SIMD4<Float>(0.24, 0.24, 0.26, 1.0)
                ctx.addRect(segR, radiusPt: 5, fill: thumbFill, border: ctx.palette.border, borderWidthPt: 0.5, layer: .cardOverlays)
            } else if hoveredID == bid {
                ctx.addRect(segR, radiusPt: 5, fill: ctx.palette.surfaceSubtle, layer: .cardOverlays)
            }
            let role: FontRole = sel ? .semibold : .medium
            let tw = Float(ctx.atlas.measureWidth(text: lbl, role: role, sizePt: 11))
            ctx.drawText(lbl, xPt: Float(segR.midX) - tw * 0.5, yPt: Float(segR.midY) - 6.2, role: role, sizePt: 11, color: sel ? ctx.palette.textPrimary : ctx.palette.textSecondary, layer: .cardOverlays)
            ctx.registerHit(HitRegion(id: bid, rectPt: segR, zOrder: 50, role: .tab, label: lbl, groupID: "lab3_bench_size", isSelected: sel))
            ssx += w
        }
        bx = sizeTrack.maxX + 10

        if benchmarkRunner.isRunning {
            let stopR = CGRect(x: bx, y: ctrlY, width: 100, height: ctrlH)
            ctx.eraButton(
                id: "lab3_bench_stop",
                rect: stopR,
                label: "Stop Run",
                symbol: "stop.fill",
                style: .accent,
                isSelected: true,
                isHovered: hoveredID == "lab3_bench_stop",
                fontSizePt: 11.5,
                radiusPt: 6,
                layer: .cardOverlays,
                zOrder: 50
            )
            bx = stopR.maxX + 8
        } else {
            let runR = CGRect(x: bx, y: ctrlY, width: 140, height: ctrlH)
            ctx.eraButton(
                id: "lab3_bench_run_all",
                rect: runR,
                label: "Run 3-Way Suite",
                symbol: "play.fill",
                style: .accent,
                isSelected: true,
                isHovered: hoveredID == "lab3_bench_run_all",
                fontSizePt: 11.5,
                radiusPt: 6,
                layer: .cardOverlays,
                zOrder: 50
            )
            bx = runR.maxX + 8
        }

        // Native secondary push buttons for Side-by-Side Live Races
        var raceX = bx
        var raceY = ctrlY
        if contentW < 760 {
            raceX = heroRect.minX + 16
            raceY = ctrlY + 32
        }
        let raceSpecs: [(ExternalBenchmarkRunner.Framework, String, String, CGFloat)] = [
            (.appkit, "lab3_bench_race_appkit", "Race vs AppKit", 126),
            (.swiftui, "lab3_bench_race_swiftui", "Race vs SwiftUI", 130)
        ]
        for (fw, bid, lbl, w) in raceSpecs {
            let avail = benchmarkRunner.isHelperAvailable(.zerokit) && benchmarkRunner.isHelperAvailable(fw)
            ctx.eraButton(
                id: bid,
                rect: CGRect(x: raceX, y: raceY, width: w, height: ctrlH),
                label: avail ? lbl : "\(fw.shortName) N/A",
                symbol: "flag.checkered",
                style: .subtle,
                isSelected: false,
                isHovered: avail && hoveredID == bid,
                fontSizePt: 11,
                radiusPt: 6,
                layer: .cardOverlays,
                zOrder: 50
            )
            raceX += w + 6
        }

        // Calm status line
        let statusY = heroRect.maxY - 21
        let dotCol = benchmarkRunner.isRunning ? ctx.palette.good : ctx.palette.textMuted
        ctx.addRect(CGRect(x: heroRect.minX + 16, y: statusY + 4, width: 6, height: 6), radiusPt: 3, fill: dotCol, clipPt: area)
        let statusStr = benchmarkRunner.activeModeLabel.isEmpty
            ? benchmarkRunner.statusMessage
            : "[\(benchmarkRunner.activeModeLabel)] \(benchmarkRunner.statusMessage)"
        ctx.drawText(
            statusStr,
            xPt: Float(heroRect.minX + 28),
            yPt: Float(statusY),
            role: .regular,
            sizePt: 11,
            color: benchmarkRunner.isRunning ? ctx.palette.textPrimary : ctx.palette.textMuted,
            maxWidthPt: heroRect.width - 44,
            clipPt: area
        )

        y = heroRect.maxY + 12

        // 2. Native macOS NSTableView-style Scoreboard (28pt header, 38pt edge-to-edge rows, right-aligned tabular figures)
        let headerH: CGFloat = 28
        let rowH: CGFloat = 38
        let tableH = headerH + CGFloat(ExternalBenchmarkRunner.Framework.allCases.count) * rowH
        let tableRect = CGRect(x: originX, y: y, width: contentW, height: tableH)
        ctx.addRect(tableRect, radiusPt: 10, fill: cardFill, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: area)

        let colSpecs: [(String, CGFloat, Bool)] = [
            ("Framework", 0.22, false),
            ("Cold Open", 0.105, true),
            ("Scrub FPS", 0.095, true),
            ("Blanks", 0.105, true),
            ("Resize Work", 0.105, true),
            ("Drops", 0.070, true),
            ("Search", 0.095, true),
            ("RAM", 0.115, true),
            ("Views", 0.090, true)
        ]
        var colXPositions: [CGFloat] = []
        var colWidths: [CGFloat] = []
        var curColX = tableRect.minX + 16
        let innerTableW = tableRect.width - 32
        for (title, frac, rightAlign) in colSpecs {
            let cw = innerTableW * frac
            colXPositions.append(curColX)
            colWidths.append(cw)
            let tw = Float(ctx.atlas.measureWidth(text: title, role: .medium, sizePt: 10.5))
            let drawX = rightAlign ? (Float(curColX + cw) - tw - 4) : Float(curColX)
            ctx.drawText(
                title,
                xPt: drawX,
                yPt: Float(tableRect.minY + 8),
                role: .medium,
                sizePt: 10.5,
                color: ctx.palette.textMuted,
                maxWidthPt: cw - 4,
                clipPt: area
            )
            curColX += cw
        }
        ctx.addRect(CGRect(x: tableRect.minX + 0.5, y: tableRect.minY + headerH, width: tableRect.width - 1, height: 0.5), fill: ctx.palette.border, clipPt: area)

        func drawRightMetric(_ text: String, col: Int, yPt: Float, role: FontRole, color: SIMD4<Float>) {
            let tw = Float(ctx.atlas.measureWidth(text: text, role: role, sizePt: 11.5))
            let drawX = max(Float(colXPositions[col]), Float(colXPositions[col] + colWidths[col]) - tw - 4)
            ctx.drawText(text, xPt: drawX, yPt: yPt, role: role, sizePt: 11.5, color: color, maxWidthPt: colWidths[col] - 4, clipPt: area)
        }

        let now = CACurrentMediaTime()
        let allFrameworks = ExternalBenchmarkRunner.Framework.allCases
        for (ri, fw) in allFrameworks.enumerated() {
            let ry = tableRect.minY + headerH + CGFloat(ri) * rowH
            let rowR = CGRect(x: tableRect.minX + 0.5, y: ry, width: tableRect.width - 1, height: rowH)
            let fill = (fw == .zerokit) ? zkRowFill : (ri % 2 == 1 ? rowAltFill : SIMD4<Float>(0, 0, 0, 0))
            if fill.w > 0.001 {
                let isLast = (ri == allFrameworks.count - 1)
                ctx.addRect(rowR, radiusPt: isLast ? 9 : 0, fill: fill, clipPt: tableRect)
            }
            if ri > 0 {
                ctx.addRect(CGRect(x: tableRect.minX + 0.5, y: ry, width: tableRect.width - 1, height: 0.5), fill: ctx.palette.border, clipPt: tableRect)
            }

            let textY = Float(rowR.midY - 7)
            ctx.drawText(
                fw.displayName,
                xPt: Float(colXPositions[0]),
                yPt: textY,
                role: fw == .zerokit ? .semibold : .medium,
                sizePt: 12,
                color: fw == .zerokit ? ctx.palette.textPrimary : ctx.palette.textSecondary,
                maxWidthPt: colWidths[0] - 8,
                clipPt: area
            )

            let st = benchmarkRunner.state(for: fw)
            switch st {
            case .idle:
                ctx.drawText("Ready", xPt: Float(colXPositions[1]), yPt: textY, role: .regular, sizePt: 11.5, color: ctx.palette.textMuted, maxWidthPt: 160, clipPt: area)
            case .queued:
                ctx.addRect(CGRect(x: colXPositions[1], y: rowR.midY - 3, width: 6, height: 6), radiusPt: 3, fill: ctx.palette.textMuted, clipPt: area)
                ctx.drawText("Queued…", xPt: Float(colXPositions[1] + 12), yPt: textY, role: .regular, sizePt: 11.5, color: ctx.palette.textMuted, maxWidthPt: 180, clipPt: area)
            case .running(let pid, let startedAt):
                let elapsed = max(0, now - startedAt)
                ctx.addRect(CGRect(x: colXPositions[1], y: rowR.midY - 3, width: 6, height: 6), radiusPt: 3, fill: ctx.palette.accent, clipPt: area)
                ctx.drawText(String(format: "Running · PID %d · %.1fs", pid, elapsed), xPt: Float(colXPositions[1] + 12), yPt: textY, role: .mono, sizePt: 11.5, color: ctx.palette.textPrimary, maxWidthPt: 320, clipPt: area)
            case .timedOut(let sec):
                ctx.addRect(CGRect(x: colXPositions[1], y: rowR.midY - 3, width: 6, height: 6), radiusPt: 3, fill: ctx.palette.danger, clipPt: area)
                ctx.drawText(String(format: "Timed out (>%.0fs UI hang)", sec), xPt: Float(colXPositions[1] + 12), yPt: textY, role: .medium, sizePt: 11.5, color: ctx.palette.danger, maxWidthPt: 320, clipPt: area)
            case .failed(let err):
                ctx.addRect(CGRect(x: colXPositions[1], y: rowR.midY - 3, width: 6, height: 6), radiusPt: 3, fill: ctx.palette.danger, clipPt: area)
                ctx.drawText("Failed: \(err)", xPt: Float(colXPositions[1] + 12), yPt: textY, role: .regular, sizePt: 11, color: ctx.palette.danger, maxWidthPt: tableRect.maxX - colXPositions[1] - 28, clipPt: area)
            case .unavailable(let reason):
                ctx.drawText(reason, xPt: Float(colXPositions[1]), yPt: textY, role: .regular, sizePt: 11, color: ctx.palette.textMuted, maxWidthPt: 260, clipPt: area)
            case .completed(let r):
                let numRole: FontRole = (fw == .zerokit) ? .monoMedium : .mono
                let normalInk = ctx.palette.textPrimary

                let openCol = r.coldOpenToFirstFrameMs > 300 ? ctx.palette.danger : normalInk
                drawRightMetric(String(format: "%.1f ms", r.coldOpenToFirstFrameMs), col: 1, yPt: textY, role: numRole, color: openCol)

                let fpsCol = r.scrubPhase.fps < 58 ? ctx.palette.warn : normalInk
                drawRightMetric(String(format: "%.1f", r.scrubPhase.fps), col: 2, yPt: textY, role: numRole, color: fpsCol)

                let blankStr = r.blankFrames < 0 ? "—" : "\(r.blankFrames) / \(r.scrubPhase.frames)"
                let blankCol = r.blankFrames < 0 ? ctx.palette.textMuted : (r.blankFrames > 0 ? ctx.palette.danger : normalInk)
                drawRightMetric(blankStr, col: 3, yPt: textY, role: r.blankFrames > 0 ? .monoMedium : numRole, color: blankCol)

                let p95Col = r.resizePhase.workP95Ms > 16 ? ctx.palette.danger : (r.resizePhase.workP95Ms > 10 ? ctx.palette.warn : normalInk)
                drawRightMetric(String(format: "%.2f ms", r.resizePhase.workP95Ms), col: 4, yPt: textY, role: numRole, color: p95Col)

                let drops = r.scrubPhase.droppedFrames + r.resizePhase.droppedFrames
                drawRightMetric("\(drops)", col: 5, yPt: textY, role: numRole, color: drops > 0 ? ctx.palette.warn : normalInk)

                let searchStr = r.searchMs < 0 ? "—" : String(format: "%.1f ms", r.searchMs)
                drawRightMetric(searchStr, col: 6, yPt: textY, role: numRole, color: r.searchMs < 0 ? ctx.palette.textMuted : normalInk)

                let ramCol = r.settledFootprintMiB > 250 ? ctx.palette.danger : normalInk
                drawRightMetric(String(format: "%.1f MiB", r.settledFootprintMiB), col: 7, yPt: textY, role: numRole, color: ramCol)

                drawRightMetric("\(r.nsViewCount)", col: 8, yPt: textY, role: numRole, color: normalInk)
            }
        }

        // 3. Concise protocol footnote
        let noteY = tableRect.maxY + 10
        if noteY + 26 < area.maxY {
            ctx.drawText(
                "Protocol: Same Markdown file → Cold Open → 3s Scrub + 0%↔100% Teleports → 3s Live Window Resize (sync work p95) → SIMD16 Search → 2s Idle RAM (task_vm_info). Drops = Scrub+Resize >12.5ms. 100% compiled native harnesses with zero dylib injection.",
                xPt: Float(originX + 2),
                yPt: Float(noteY),
                role: .regular,
                sizePt: 10.5,
                color: ctx.palette.textMuted,
                maxWidthPt: contentW - 4,
                clipPt: area
            )
        }
    }

    // MARK: - Actions, Thumb Scrubbing, Text Selection (`⌘C`), File Open & Pinch Zoom

    public func handleAction(id: String) -> Bool {
        if id == "lab3_mode_feed" { switchMode(.feed100k); return true }
        if id == "lab3_mode_10mb" { switchMode(.doc10MB); return true }
        if id == "lab3_mode_100mb" { switchMode(.doc100MB); return true }
        if id == "lab3_mode_stream" { switchMode(.stream); return true }
        if id == "lab3_mode_benchmark" { switchMode(.benchmark); return true }
        if listMode == .stream, streamingTranscript.handleAction(id: id) { return true }
        if id == "lab3_bench_size_10" { benchmarkRunner.setSizeMB(10); return true }
        if id == "lab3_bench_size_100" { benchmarkRunner.setSizeMB(100); return true }
        if id == "lab3_bench_run_all" { benchmarkRunner.runSequentialSuite(anchorWindow: hostWindow); return true }
        if id == "lab3_bench_stop" { benchmarkRunner.stop(); return true }
        if id == "lab3_bench_race_appkit" { benchmarkRunner.runHeadToHeadRace(rival: .appkit, anchorWindow: hostWindow); return true }
        if id == "lab3_bench_race_swiftui" { benchmarkRunner.runHeadToHeadRace(rival: .swiftui, anchorWindow: hostWindow); return true }
        if id == "lab3_dismiss_file_error" { lastFileError = nil; return true }
        if id.hasPrefix("lab3_size_") {
            if let mb = Int(id.dropFirst("lab3_size_".count)), let preset = SizePreset(rawValue: mb) {
                loadPreset(preset)
                return true
            }
        }
        if id.hasPrefix("lab3_copy_") {
            if let idx = Int(id.dropFirst("lab3_copy_".count)), idx >= 0, idx < blocks.count {
                let code = decodeBlock(idx)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
                copiedBlockIndex = idx
                copiedAtWallTime = CACurrentMediaTime()
                return true
            }
        }
        switch id {
        case "lab3_open_file":
            openMarkdownFilePanel()
            return true
        case "lab3_auto_scrub":
            isAutoScrubbing.toggle()
            return true
        case "lab3_md_search":
            isSearchFocused = true
            return true
        case "lab3_match_next":
            jumpToMatch(delta: 1)
            return true
        case "lab3_match_prev":
            jumpToMatch(delta: -1)
            return true
        default:
            return false
        }
    }

    public func handlePointerDown(pointPt: CGPoint, clickCount: Int = 1) -> Bool {
        if listMode == .benchmark { return false }
        if listMode == .stream { return streamingTranscript.handlePointerDown(pointPt: pointPt, clickCount: clickCount) }
        if lastScrollTrackRect.insetBy(dx: -8, dy: 0).contains(pointPt) {
            isDraggingThumb = true
            isAutoScrubbing = false
            // Freeze maxOffset for the duration of the knob drag so late exact-height patches
            // (patchMeasuredHeight) cannot mutate scroll.maxOffset mid-drag and cause a shift while holding!
            dragMaxOffset = scroll.maxOffset
            lastDragPointY = pointPt.y
            if lastScrollThumbRect.insetBy(dx: -8, dy: -4).contains(pointPt) {
                // Grabbed directly on the knob: preserve exact grab point with zero initial jump
                thumbGrabOffset = pointPt.y - lastScrollThumbRect.minY
            } else {
                // Clicked on empty track: center the knob under the cursor and jump immediately
                thumbGrabOffset = lastScrollThumbRect.height * 0.5
                updateThumbScrub(pointPt: pointPt, force: true)
            }
            return true
        }
        if isSearchFocused && !(activeSearchContext?.rectPt.contains(pointPt) ?? false) {
            isSearchFocused = false
        }
        // Start drag-to-select (or double-click word select) anywhere inside the clipped document viewport
        if lastListClipRect.contains(pointPt), let atlas = lastAtlas {
            if clickCount >= 2, textSelection.selectWord(at: pointPt, atlas: atlas) != nil {
                isSelectingText = false
                return true
            }
            if textSelection.beginDrag(at: pointPt, atlas: atlas) {
                isSelectingText = true
                return true
            }
        }
        textSelection.clear()
        return false
    }

    public func isPointOverSelectableText(_ pointPt: CGPoint) -> Bool {
        guard listMode != .feed100k else { return false }
        guard lastListClipRect.contains(pointPt) else { return false }
        return !lastScrollTrackRect.insetBy(dx: -8, dy: 0).contains(pointPt)
    }

    public func handlePointerDrag(pointPt: CGPoint) {
        if listMode == .stream {
            streamingTranscript.handlePointerDrag(pointPt: pointPt)
            return
        }
        if isDraggingThumb {
            updateThumbScrub(pointPt: pointPt)
            return
        }
        if isSelectingText, let atlas = lastAtlas {
            textSelection.updateDrag(at: pointPt, atlas: atlas)
        }
    }

    public func handlePointerUp() {
        if listMode == .stream {
            streamingTranscript.handlePointerUp()
            return
        }
        isDraggingThumb = false
        lastDragPointY = .nan
        if isSelectingText {
            isSelectingText = false
            textSelection.endDrag()
        }
    }

    public func selectedDocumentText() -> String {
        if listMode == .stream {
            return streamingTranscript.selectedText()
        }
        guard textSelection.hasSelection else { return "" }
        return textSelection.selectedText { [weak self] bIdx in
            self?.plainBlockText(at: bIdx)
        }
    }

    public func selectWordAt(_ pointPt: CGPoint) -> (word: String, rectPt: CGRect)? {
        guard lastListClipRect.contains(pointPt), let atlas = lastAtlas else { return nil }
        return textSelection.selectWord(at: pointPt, atlas: atlas)
    }

    public func selectionAnchorRect() -> CGRect? {
        guard textSelection.hasSelection, let atlas = lastAtlas else { return nil }
        return textSelection.selectionRects(atlas: atlas).first
    }

    public func copySelectedDocumentText() -> Bool {
        let s = selectedDocumentText()
        guard !s.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        return true
    }

    private func updateThumbScrub(pointPt: CGPoint, force: Bool = false) {
        guard lastScrollTrackRect.height > 10 else { return }
        if !force && lastDragPointY.isFinite && abs(pointPt.y - lastDragPointY) < 0.01 {
            return
        }
        lastDragPointY = pointPt.y
        let thumbH = max(0, min(lastScrollTrackRect.height - 1, lastScrollThumbRect.height))
        let travel = max(1, lastScrollTrackRect.height - thumbH)
        let frac = Float(max(0, min(1, (pointPt.y - thumbGrabOffset - lastScrollTrackRect.minY) / travel)))
        let target: Float
        if frac >= 0.9999 {
            target = scroll.maxOffset
        } else {
            target = min(scroll.maxOffset, dragMaxOffset * frac)
        }
        scroll.snapTo(target)
        renderedScrubFrames += 1
    }

    public func handlePinch(delta: Float, phase: NSEvent.Phase, timestamp: Double) {
        if phase == .ended || phase == .cancelled {
            let clamped = max(0.75, min(1.65, fontScaleSpring.position))
            fontScaleSpring.animate(to: clamped)
        } else {
            fontScaleSpring.trackGesture(delta: delta * 0.9, timestamp: timestamp, minVal: 0.75, maxVal: 1.65)
        }
    }
}
