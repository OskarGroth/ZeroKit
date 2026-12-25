import CoreGraphics
import Darwin
import Foundation
import QuartzCore
import ZeroKitCore
import simd

/// Read-only POSIX `mmap` wrapper with deterministic `munmap` on `deinit`.
/// Keeps the entire 100 MB Markdown corpus off the Swift heap as clean evictable file-backed pages.
public final class MMapReadOnlyBuffer: @unchecked Sendable {
    public let baseAddress: UnsafePointer<UInt8>
    public let byteCount: Int
    public let fileURL: URL

    public init?(url: URL) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0 else { return nil }
        let size = Int(st.st_size)
        guard size > 0 else { return nil }

        let ptr = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0)
        guard let mapped = ptr, mapped != MAP_FAILED else { return nil }
        self.baseAddress = UnsafePointer(mapped.assumingMemoryBound(to: UInt8.self))
        self.byteCount = size
        self.fileURL = url
    }

    deinit {
        munmap(UnsafeMutableRawPointer(mutating: baseAddress), byteCount)
    }
}

/// High-precision `Double` scroll axis for 60M+ pt documents where `Float` ULP (>= 4 pt) would
/// drop 1 pt drags and prevent overscroll rubber-band springs from settling to `0 Hz Idle`.
public struct DoubleScrollAxis: Sendable {
    public var offset: Double = 0
    public var velocity: Double = 0
    public var contentExtent: Double = 0
    public var viewportExtent: Double = 0
    public var isGestureActive: Bool = false

    public var maxOffset: Double { max(0, contentExtent - viewportExtent) }
    /// Bound rubber-band overscroll relative to viewport height so compact landscape viewports never blank on hard flicks!
    public var maxOverscroll: Double { min(120.0, max(24.0, viewportExtent * 0.42)) }

    public init() {}

    public mutating func updateExtents(content: Double, viewport: Double) {
        contentExtent = max(0, content)
        viewportExtent = max(1, viewport)
        if !isGestureActive && abs(velocity) < 0.01 {
            offset = max(0, min(maxOffset, offset))
        }
    }

    public mutating func snapTo(_ target: Double) {
        offset = max(0, min(maxOffset, target))
        velocity = 0
        isGestureActive = false
    }

    public mutating func applyDelta(_ delta: Double, isGestureBegan: Bool, isGestureEnded: Bool) {
        if isGestureBegan {
            isGestureActive = true
            velocity = 0
        }
        if abs(delta) > 0 {
            let maxO = maxOffset
            if offset < 0 || offset > maxO {
                offset += delta * 0.42
            } else {
                offset += delta
            }
            let over = maxOverscroll
            offset = max(-over, min(maxO + over, offset))
        }
        if isGestureEnded {
            isGestureActive = false
        }
    }

    /// Advances inertial deceleration and boundary rubber-band snapback in `Double` precision.
    /// Returns `false` cleanly when settled so `CADisplayLink` suspends to `0 Hz Idle`.
    @discardableResult
    public mutating func step(dt rawDt: Float) -> Bool {
        let dt = Double(max(1.0 / 240.0, min(1.0 / 20.0, rawDt)))
        if isGestureActive { return false }

        let maxO = maxOffset
        let over = maxOverscroll
        if offset < 0 || offset > maxO {
            offset = max(-over, min(maxO + over, offset))
            let target = offset < 0 ? 0.0 : maxO
            let x0 = offset - target
            let v0 = velocity
            // Analytical closed-form critically damped spring: unconditionally stable at 20/30/60/120 Hz!
            let omega = 2.0 * Double.pi / 0.24
            let decay = exp(-omega * dt)
            let c2 = v0 + omega * x0
            let x1 = (x0 + c2 * dt) * decay
            let v1 = (v0 - omega * c2 * dt) * decay
            // Stop outward-boundary recovery the instant it reaches or crosses target (never launches inertial scroll!)
            if (x0 > 0 && x1 <= 0) || (x0 < 0 && x1 >= 0) || (abs(x1) < 0.08 && abs(v1) < 1.2) {
                offset = target
                velocity = 0
                return false
            }
            offset = max(-over, min(maxO + over, target + x1))
            velocity = v1
            return true
        }

        if abs(velocity) > 0.5 {
            offset += velocity * dt
            // Apple UIScrollView deceleration curve (~0.998 per ms -> exp(-2.85 * dt))
            velocity *= exp(-2.85 * dt)
            if offset < 0 || offset > maxO {
                offset = max(-over, min(maxO + over, offset))
                velocity *= 0.35
                if offset <= -over || offset >= maxO + over {
                    velocity = 0
                }
            }
            if abs(velocity) <= 1.2 && offset >= 0 && offset <= maxO {
                velocity = 0
                return false
            }
            return true
        }

        velocity = 0
        return false
    }
}

/// Cross-platform (iOS + macOS tests) 100 MB Zero-Blanking Markdown Viewer.
///
/// Systems architecture:
/// - **Zero-copy POSIX `mmap`** of a deterministic varied `100.0 MB` UTF-8 Markdown corpus (~850k blocks)
///   streamed to temp storage in 256 KB chunks (zero 100 MB peak heap spike!).
/// - **Multi-core NEON `memchr` UTF-8 block indexer + background 256-block chunk summary builder**
///   (zero O(N) block traversal on the main actor!).
/// - **`Double`-precision 2-level chunk prefix sums** (`O(N/256)` reflow + `O(log(N/256) + 256)` lookup)
///   eliminating 61M pt `Float` quantization so bottom overscroll always settles cleanly to `0 Hz Idle`.
/// - **Consistent per-chunk height cache eviction**, **pre-draw scroll anchoring**, **syntax-aware code line wrapping**,
///   and **grab-offset-preserving fast-scrubber** reaching exact `100%` (`1.0`).
@MainActor
public final class MobileMarkdown100MBLab {
    public nonisolated static let defaultTargetBytes: Int = 100 * 1024 * 1024 // 104,857,600 bytes (100.0 MB)
    private nonisolated static let chunkSize: Int = 256

    public enum LoadState: Equatable, Sendable {
        case idle
        case loading
        case ready
        case failed(String)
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

    public struct Block: Sendable {
        public let kind: BlockKind
        public let langIndex: UInt8
        public let lineCount: UInt16
        public let byteStart: UInt32
        public let byteLength: UInt32
        public let approxChars: UInt32
    }

    public struct BlockChunk: Sendable {
        public let startBlock: Int
        public let endBlock: Int
        public var yStart: Double
        public var totalHeight: Double
        public var exactSynced: Bool
        public let h1Chars: Double
        public let h1Count: Double
        public let h2Chars: Double
        public let h2Count: Double
        public let h3Chars: Double
        public let h3Count: Double
        public let bodyChars: Double
        public let bodyCount: Double
        public let quoteChars: Double
        public let quoteCount: Double
        public let bulletChars: Double
        public let bulletCount: Double
        public let codeLineSum: Double
        public let codeBlockCount: Double
        public let dividerCount: Double
    }

    private enum InlineStyle: Equatable {
        case regular, bold, italic, code, link
    }

    private struct InlineSpan {
        let text: String
        let style: InlineStyle
    }

    private struct InlineAtom {
        let text: String
        let style: InlineStyle
        let widthPt: Float
    }

    private struct InlineAtomKey: Hashable {
        let blockIndex: Int
        let sizeTenths: Int
    }

    private enum SyntaxTokenKind: UInt8 {
        case keyword, type, call, string, number, comment, identifier, punctuation
    }

    private struct SyntaxToken {
        let text: String
        let kind: SyntaxTokenKind
    }

    private struct WrappedCodeCacheKey: Hashable {
        let blockIndex: Int
        let widthBucket: Int
    }

    private struct CachedCodeBlock {
        let wrappedLines: [[SyntaxToken]]
    }

    public struct IndexedPayload: Sendable {
        public let mapped: MMapReadOnlyBuffer
        public let blocks: [Block]
        public let chunks: [BlockChunk]
        public let totalLines: Int
        public let elapsedMs: Double
    }

    // Public state & telemetry
    public private(set) var loadState: LoadState = .idle
    public private(set) var mappedBuffer: MMapReadOnlyBuffer?
    public private(set) var blocks: [Block] = []
    public private(set) var chunks: [BlockChunk] = []
    public private(set) var totalLines: Int = 0
    public private(set) var coldIndexMs: Double = 0
    public private(set) var totalContentHeight: Double = 0
    public private(set) var blankFrameCount: Int = 0
    public private(set) var lastVisibleBlockRange: Range<Int> = 0..<0
    public private(set) var lastDrawnBlockCount: Int = 0

    // Interactive Double-precision scroll & scrub state
    public var scroll = DoubleScrollAxis()
    public var isAutoScrubbing: Bool = false
    private var scrubPhase: Double = 0
    private var loadGeneration: UInt64 = 0
    private var pendingScrollFraction: Double? = nil

    // Layout & touch geometry
    public private(set) var viewportRect: CGRect = .zero
    public private(set) var scrubTrackRect: CGRect = .zero
    public private(set) var scrubThumbRect: CGRect = .zero
    public private(set) var scrubHitRect: CGRect = .zero
    public private(set) var isDraggingThumb: Bool = false
    public private(set) var isPinnedToBottom: Bool = false
    private var thumbGrabStartY: CGFloat = 0
    private var thumbGrabStartFrac: Double = 0
    private var thumbGrabStartOffset: Double = 0
    private var thumbGrabStartPinned: Bool = false
    private var thumbGrabTravel: CGFloat = 1
    private var activeViewportHeight: Double = 518.0
    private var lastAnchoredChunk: Int = -1
    private var lastLayoutWidth: Float = -1
    private var measuredHeights: [Int: Double] = [:]

    // Bounded FIFO/LRU caches for visible blocks only (strictly bounded, incremental eviction)
    private var decodedCache: [Int: String] = [:]
    private var decodedOrder: [Int] = []
    private var inlineAtomCache: [InlineAtomKey: [InlineAtom]] = [:]
    private var inlineAtomOrder: [InlineAtomKey] = []
    private var syntaxCache: [WrappedCodeCacheKey: CachedCodeBlock] = [:]
    private var syntaxOrder: [WrappedCodeCacheKey] = []
    private weak var lastAtlas: GlyphAtlas?

    private static let languageNames: [String] = ["Code", "TypeScript", "Swift", "Metal", "Rust", "Python", "JSON", "Bash"]

    public var isLoaded: Bool {
        if case .ready = loadState { return !blocks.isEmpty && mappedBuffer != nil }
        return false
    }

    public var byteCount: Int {
        mappedBuffer?.byteCount ?? 0
    }

    public var formattedSizeMB: String {
        let mb = Double(byteCount) / (1024.0 * 1024.0)
        return String(format: "%.1f MB", mb)
    }

    public var formattedBlockCount: String {
        let n = blocks.count
        if n >= 1000 {
            return String(format: "%dk", n / 1000)
        }
        return "\(n)"
    }

    public var scrollFraction: Double {
        guard scroll.maxOffset > 1 else { return 0 }
        return max(0, min(1, scroll.offset / scroll.maxOffset))
    }

    public init() {}

    // MARK: - Deterministic Streaming 100 MB Corpus Generator + Zero-Copy mmap

    public nonisolated static func defaultCacheURL(targetBytes: Int = defaultTargetBytes) -> URL {
        let tag = targetBytes == defaultTargetBytes ? "100mb" : "\(targetBytes)b"
        return FileManager.default.temporaryDirectory.appendingPathComponent("zerokit_ios_\(tag)_v2.md")
    }

    /// Streams a genuinely varied, monotonically numbered UTF-8 Markdown file directly to disk
    /// in 256 KB chunks via atomic rename (zero 100 MB transient heap spike!).
    ///
    /// Safety: When `url` points to an existing file on disk that is NOT the internal temporary cache path,
    /// this function refuses to overwrite user data unless `allowOverwrite` is explicitly `true`.
    public nonisolated static func ensureCorpusFileOnDisk(
        targetBytes: Int = defaultTargetBytes,
        url: URL? = nil,
        allowOverwrite: Bool = false
    ) -> URL? {
        let dest = url ?? defaultCacheURL(targetBytes: targetBytes)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path),
           let sz = (attrs[.size] as? NSNumber)?.intValue {
            if sz == targetBytes {
                return dest
            }
            if url != nil && !allowOverwrite {
                return dest
            }
        }

        let tmpURL = dest.appendingPathExtension("tmp.\(UUID().uuidString)")
        let fd = open(tmpURL.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { return nil }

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
        let mediumNotes: [[UInt8]] = [
            Array("**Observation:** `pageCache` entries accumulate during high-churn scans unless unpinned descriptors evict before checkpoint boundaries (see [Cache Spec](https://spec.zerokit.dev/cache)).\n\n".utf8),
            Array("**Observation:** Variable-width log frames invalidate cached offsets whenever block boundaries shift during compaction or *live column resize*.\n\n".utf8),
            Array("**Observation:** Bursty write workloads saturate sequential flush queues unless backpressure signals throttle writers early.\n\n".utf8)
        ]
        let deepDives: [[UInt8]] = [
            Array("**Deep Dive:** Under sustained 120 Hz ProMotion scrubbing across 850k blocks, naive engines measure paragraphs linearly and drop frames. Partitioning read-only `mmap` UTF-8 pages into `256`-block summary chunks keeps reflow in `O(N/256)` time while reconciling visible blocks on demand. See [Reflow Architecture](https://spec.zerokit.dev/reflow).\n\n".utf8),
            Array("**Postmortem:** During a 6-hour stress run, tail latency widened from `1.8 ms` to `14.2 ms` until metadata index pages were isolated and UTF-8 slices were streamed directly off immutable mapped pages with zero heap churn. Archived in [Incident #8841](https://spec.zerokit.dev/inc-8841).\n\n".utf8)
        ]
        let quotes: [[UInt8]] = [
            Array("> Architecture note: visible blocks decode directly off read-only `mmap` pages without building an in-memory AST.\n\n".utf8),
            Array("> Indexing note: `256`-block chunk summaries enable `O(N/256)` offset recomputation on orientation change.\n\n".utf8),
            Array("> Power note: CADisplayLink pauses to `0 Hz` the instant momentum settles.\n\n".utf8)
        ]

        let swA = Array("```swift\n// Segmented range reader #".utf8)
        let swB = Array("\nlet range = locateVisible(scrollY: y, vpH: h)\nfor idx in range {\n    let bh = measureBlock(blocks[idx], tag: \"s".utf8)
        let swC = Array("\")\n    patchChunkDelta(idx, exactHeight: bh)\n}\n```\n\n".utf8)

        let tsA = Array("```typescript\n// Storage audit entry #".utf8)
        let tsB = Array("\ninterface Segment { id: number; bytes: number; }\nfunction reconcile(limit: number, map: Map<string, Segment>) {\n  if (limit > ".utf8)
        let tsC = Array(") { map.delete(`seg_${limit}`); }\n  return map.size;\n}\n```\n\n".utf8)

        let mtA = Array("```metal\n// Edge falloff kernel #".utf8)
        let mtB = Array("\nfloat z = (yPt - u.cutoff) / (1.414 * max(u.sigma, 1.0));\nfloat mask = 0.5 * approxErfc(z);\nreturn float4(saturate(rgb), mask); // stride ".utf8)
        let mtC = Array("\n```\n\n".utf8)

        let pyA = Array("```python\n# Telemetry validator #".utf8)
        let pyB = Array("\ndef verify_zero_blanking(dts, budget=8.33) -> bool:\n    return all(dt <= budget for dt in dts) and len(dts) >= ".utf8)
        let pyC = Array("\n```\n\n".utf8)

        let h1Prefix = Array("# Section ".utf8)
        let h2Prefix = Array("## Review #".utf8)
        let h3Prefix = Array("### Subsystem Note #".utf8)
        let midDot = Array(" · ".utf8)
        let nl2: [UInt8] = [0x0A, 0x0A]
        let list1 = Array("1. Verify `pageCache` eviction threshold at entry #".utf8)
        let list2 = Array("\n2. Validate `0% -> 100%` fast-scrub latency across `mmap` pages.\n".utf8)
        let list3 = Array("3. Confirm **monotonic chunk sums** hold across portrait & landscape.\n\n---\n\n".utf8)

        let flushThreshold = 256 * 1024
        var chunk: [UInt8] = []
        chunk.reserveCapacity(flushThreshold + 8192)
        var digits: [UInt8] = []
        digits.reserveCapacity(20)
        var writtenTotal = 0
        var writeFailed = false

        func flushChunk(capBytes: Int? = nil) {
            let count = capBytes ?? chunk.count
            guard count > 0, !writeFailed else { return }
            chunk.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { writeFailed = true; return }
                var off = 0
                while off < count {
                    let n = Darwin.write(fd, base.advanced(by: off), count - off)
                    if n <= 0 {
                        if errno == EINTR { continue }
                        writeFailed = true
                        return
                    }
                    off += n
                }
            }
            writtenTotal += count
            chunk.removeAll(keepingCapacity: true)
        }

        @inline(__always)
        func appendInt(_ v: Int) {
            if v == 0 { chunk.append(0x30); return }
            digits.removeAll(keepingCapacity: true)
            var x = v
            while x > 0 {
                digits.append(UInt8(48 + (x % 10)))
                x /= 10
            }
            for b in digits.reversed() { chunk.append(b) }
        }

        // Reserve room for a structurally complete Markdown epilogue so the exact-size file NEVER ends mid-word or inside a code fence!
        let reserveTail = 960
        var sec = 1
        var rng: UInt64 = 0x9E37_79B9_7F4A_7C15
        while writtenTotal + chunk.count + reserveTail < targetBytes && !writeFailed {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
            let tIdx = Int(rng % UInt64(topics.count))
            let mIdx = Int((rng >> 8) % UInt64(mediumNotes.count))
            let qIdx = Int((rng >> 16) % UInt64(quotes.count))
            let variant = Int((rng >> 24) % 4)

            let hPrefix = (sec % 5 == 1) ? h1Prefix : ((sec % 5 == 0) ? h3Prefix : h2Prefix)
            chunk.append(contentsOf: hPrefix)
            appendInt(sec)
            chunk.append(contentsOf: midDot)
            chunk.append(contentsOf: topics[tIdx])
            chunk.append(contentsOf: nl2)

            switch variant {
            case 0:
                chunk.append(contentsOf: shortNotes[sec % shortNotes.count])
                chunk.append(contentsOf: swA); appendInt(sec)
                chunk.append(contentsOf: swB); appendInt(sec)
                chunk.append(contentsOf: swC)
            case 1:
                chunk.append(contentsOf: deepDives[sec % deepDives.count])
                chunk.append(contentsOf: tsA); appendInt(sec)
                chunk.append(contentsOf: tsB); appendInt(64 + (sec % 900))
                chunk.append(contentsOf: tsC)
                chunk.append(contentsOf: quotes[qIdx])
            case 2:
                chunk.append(contentsOf: mediumNotes[mIdx])
                chunk.append(contentsOf: mtA); appendInt(sec)
                chunk.append(contentsOf: mtB); appendInt(16 + (sec % 128))
                chunk.append(contentsOf: mtC)
                chunk.append(contentsOf: list1); appendInt(sec * 7)
                chunk.append(contentsOf: list2)
                chunk.append(contentsOf: list3)
            default:
                chunk.append(contentsOf: mediumNotes[mIdx])
                chunk.append(contentsOf: pyA); appendInt(sec)
                chunk.append(contentsOf: pyB); appendInt(24 + (sec % 60))
                chunk.append(contentsOf: pyC)
                chunk.append(contentsOf: quotes[qIdx])
            }
            sec += 1
            if chunk.count >= flushThreshold {
                flushChunk()
            }
        }
        if !writeFailed {
            flushChunk()
            let remaining = targetBytes - writtenTotal
            if remaining > 0 {
                // Build a structurally complete, byte-exact Markdown epilogue ending cleanly with ".\n"
                let heading = Array("# End of ZeroKit Markdown Corpus\n\n".utf8)
                let summary = Array("All sections verified with zero-copy POSIX mmap, monotonic chunk prefix sums, and complete UTF-8 structure.".utf8)
                let fillerUnit = Array(" Zero-blanking verified.".utf8) // 24 bytes
                var tail: [UInt8] = []
                tail.reserveCapacity(remaining)
                if remaining >= heading.count + summary.count + 1 {
                    tail.append(contentsOf: heading)
                    tail.append(contentsOf: summary)
                    while remaining - tail.count >= fillerUnit.count + 1 {
                        tail.append(contentsOf: fillerUnit)
                    }
                    let padSpaces = remaining - tail.count - 1
                    if padSpaces > 0 {
                        // Valid invisible trailing whitespace before final newline (exact byte count, zero visual clutter!)
                        for _ in 0..<padSpaces { tail.append(0x20) }
                    }
                    tail.append(0x0A)
                } else {
                    let prefix = Array("# End.".utf8)
                    if remaining >= prefix.count + 1 {
                        tail.append(contentsOf: prefix)
                        while tail.count + 1 < remaining { tail.append(0x20) }
                        tail.append(0x0A)
                    } else {
                        for _ in 0..<max(0, remaining - 1) { tail.append(0x20) }
                        tail.append(0x0A)
                    }
                }
                chunk.append(contentsOf: tail)
                flushChunk(capBytes: remaining)
            }
        }
        let closeOK = (close(fd) == 0)

        guard !writeFailed && closeOK && writtenTotal == targetBytes else {
            unlink(tmpURL.path)
            return nil
        }
        if url != nil && !allowOverwrite {
            if renamex_np(tmpURL.path, dest.path, UInt32(RENAME_EXCL)) != 0 {
                let err = errno
                unlink(tmpURL.path)
                if err == EEXIST {
                    return dest
                }
                return nil
            }
            return dest
        }
        if rename(tmpURL.path, dest.path) != 0 {
            unlink(tmpURL.path)
            return nil
        }
        return dest
    }

    /// Maximum supported file size for 32-bit block offsets (`~4 GiB - 1 KiB`).
    public nonisolated static let maxSupportedFileBytes: Int = Int(UInt32.max) - 1024

    /// Read-only `mmap` + multi-core NEON `memchr` block indexing for an existing Markdown file on disk.
    /// Never modifies or overwrites the caller's file. Rejects files exceeding `maxSupportedFileBytes`.
    public nonisolated static func indexExistingFile(at url: URL) -> IndexedPayload? {
        let t0 = CACurrentMediaTime()
        guard let mapped = MMapReadOnlyBuffer(url: url),
              mapped.byteCount <= maxSupportedFileBytes else {
            return nil
        }
        let (blocks, lines) = indexUTF8BufferParallel(base: mapped.baseAddress, totalBytes: mapped.byteCount)
        let chunks = buildChunkSummaryTable(for: blocks)
        let ms = (CACurrentMediaTime() - t0) * 1000.0
        return IndexedPayload(mapped: mapped, blocks: blocks, chunks: chunks, totalLines: lines, elapsedMs: ms)
    }

    /// Background-safe generation + read-only `mmap` + multi-core NEON `memchr` block indexing
    /// + 256-block chunk summary table construction (ZERO main-thread O(N) block traversal!).
    ///
    /// When `url` is provided and already exists on disk, it is opened strictly read-only (never overwritten!).
    /// When `url` is `nil` (or points to a non-existent path), generates the deterministic synthetic corpus.
    public nonisolated static func buildAndIndexCorpus(
        targetBytes: Int = defaultTargetBytes,
        url: URL? = nil
    ) -> IndexedPayload? {
        if let explicitURL = url, FileManager.default.fileExists(atPath: explicitURL.path) {
            return indexExistingFile(at: explicitURL)
        }
        let clampedTarget = min(max(1, targetBytes), maxSupportedFileBytes)
        let t0 = CACurrentMediaTime()
        guard let fileURL = ensureCorpusFileOnDisk(targetBytes: clampedTarget, url: url),
              let mapped = MMapReadOnlyBuffer(url: fileURL),
              mapped.byteCount <= maxSupportedFileBytes else {
            return nil
        }
        let (blocks, lines) = indexUTF8BufferParallel(base: mapped.baseAddress, totalBytes: mapped.byteCount)
        let chunks = buildChunkSummaryTable(for: blocks)
        let ms = (CACurrentMediaTime() - t0) * 1000.0
        return IndexedPayload(mapped: mapped, blocks: blocks, chunks: chunks, totalLines: lines, elapsedMs: ms)
    }

    public func ensureLoadedAsync(
        targetBytes: Int = defaultTargetBytes,
        url: URL? = nil,
        onReady: @escaping @MainActor () -> Void
    ) {
        if case .ready = loadState, mappedBuffer != nil, !blocks.isEmpty { return }
        if case .loading = loadState { return }
        loadState = .loading
        loadGeneration &+= 1
        let gen = loadGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let payload = MobileMarkdown100MBLab.buildAndIndexCorpus(targetBytes: targetBytes, url: url)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadGeneration == gen else { return }
                if let p = payload {
                    self.installPayload(p)
                } else {
                    self.loadState = .failed("Unable to map 100 MB Markdown file")
                }
                onReady()
            }
        }
    }

    /// Synchronous helper strictly for unit tests.
    @discardableResult
    public func loadSynchronously(targetBytes: Int = defaultTargetBytes, url: URL? = nil) -> Bool {
        loadGeneration &+= 1
        guard let payload = Self.buildAndIndexCorpus(targetBytes: targetBytes, url: url) else {
            loadState = .failed("Unable to map Markdown file")
            return false
        }
        installPayload(payload)
        return true
    }

    /// Main-actor installation performs ONLY O(chunks) (~3,300 chunks, < 0.2 ms) — ZERO O(N) block scan!
    private func installPayload(_ payload: IndexedPayload) {
        clearCaches(keepingCapacity: false)
        measuredHeights.removeAll(keepingCapacity: false)
        mappedBuffer = payload.mapped
        blocks = payload.blocks
        chunks = payload.chunks
        totalLines = payload.totalLines
        coldIndexMs = payload.elapsedMs
        blankFrameCount = 0
        lastLayoutWidth = -1
        recomputeChunkPrefixSums(widthPt: 340)
        loadState = .ready
        if let pendingFrac = pendingScrollFraction {
            pendingScrollFraction = nil
            jumpToFraction(pendingFrac)
        } else {
            scroll.snapTo(0)
        }
    }

    /// Releases the `mmap` handle (deterministically calling `munmap`), blocks, chunks, and LRU caches.
    public func releaseMappedBuffer() {
        loadGeneration &+= 1
        isAutoScrubbing = false
        isDraggingThumb = false
        mappedBuffer = nil
        blocks.removeAll(keepingCapacity: false)
        chunks.removeAll(keepingCapacity: false)
        measuredHeights.removeAll(keepingCapacity: false)
        clearCaches(keepingCapacity: false)
        totalLines = 0
        totalContentHeight = 0
        lastVisibleBlockRange = 0..<0
        lastLayoutWidth = -1
        loadState = .idle
    }

    private func clearCaches(keepingCapacity: Bool) {
        decodedCache.removeAll(keepingCapacity: keepingCapacity)
        decodedOrder.removeAll(keepingCapacity: keepingCapacity)
        inlineAtomCache.removeAll(keepingCapacity: keepingCapacity)
        inlineAtomOrder.removeAll(keepingCapacity: keepingCapacity)
        syntaxCache.removeAll(keepingCapacity: keepingCapacity)
        syntaxOrder.removeAll(keepingCapacity: keepingCapacity)
    }

    // MARK: - Multi-Core NEON `memchr` UTF-8 Block Indexer + Background Chunk Summary Builder

    @inline(__always)
    private nonisolated static func findNewline(_ base: UnsafePointer<UInt8>, _ start: Int, _ end: Int) -> Int {
        if start >= end { return end }
        if let hit = memchr(base.advanced(by: start), 0x0A, end - start) {
            return base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
        }
        return end
    }

    @inline(__always)
    private nonisolated static func matchBuiltinLanguage(_ base: UnsafePointer<UInt8>, _ start: Int, _ end: Int) -> UInt8 {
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
            if (c0 == 0x74 || c0 == 0x6A) && c1 == 0x73 { return 1 }
            if c0 == 0x72 && c1 == 0x73 { return 4 }
            if c0 == 0x70 && c1 == 0x79 { return 5 }
            if c0 == 0x73 && c1 == 0x68 { return 7 }
        case 4:
            if c0 == 0x72 && lc(start + 1) == 0x75 && lc(start + 2) == 0x73 && lc(start + 3) == 0x74 { return 4 }
            if c0 == 0x6A && lc(start + 1) == 0x73 && lc(start + 2) == 0x6F && lc(start + 3) == 0x6E { return 6 }
            if c0 == 0x62 && lc(start + 1) == 0x61 && lc(start + 2) == 0x73 && lc(start + 3) == 0x68 { return 7 }
        case 5:
            if c0 == 0x73 && lc(start + 1) == 0x77 && lc(start + 2) == 0x69 && lc(start + 3) == 0x66 && lc(start + 4) == 0x74 { return 2 }
            if c0 == 0x6D && lc(start + 1) == 0x65 && lc(start + 2) == 0x74 && lc(start + 3) == 0x61 && lc(start + 4) == 0x6C { return 3 }
        case 6:
            if c0 == 0x70 && lc(start + 1) == 0x79 && lc(start + 2) == 0x74 && lc(start + 3) == 0x68 && lc(start + 4) == 0x6F && lc(start + 5) == 0x6E { return 5 }
        case 10:
            if c0 == 0x74 && lc(start + 1) == 0x79 && lc(start + 2) == 0x70 && lc(start + 3) == 0x65 { return 1 }
            if c0 == 0x6A && lc(start + 1) == 0x61 && lc(start + 2) == 0x76 && lc(start + 3) == 0x61 { return 1 }
        default:
            break
        }
        return 0
    }

    private nonisolated static func indexUTF8BufferParallel(base: UnsafePointer<UInt8>, totalBytes: Int) -> ([Block], Int) {
        guard totalBytes > 0 else { return ([], 0) }
        let workers: Int = totalBytes < 4_194_304
            ? 1
            : min(8, min(ProcessInfo.processInfo.activeProcessorCount, max(2, totalBytes / 4_194_304)))
        if workers <= 1 {
            return indexUTF8Slice(base: base, start: 0, end: totalBytes)
        }

        var roughBounds = [Int](repeating: 0, count: workers + 1)
        roughBounds[workers] = totalBytes
        for w in 1..<workers {
            let approx = (totalBytes * w) / workers
            let nl = findNewline(base, approx, totalBytes)
            roughBounds[w] = min(totalBytes, nl + 1)
        }

        final class FenceSlot: @unchecked Sendable { var count: Int = 0 }
        let fenceSlots = (0..<workers).map { _ in FenceSlot() }
        let rawAddr = UInt(bitPattern: base)
        let roughSnap = roughBounds
        DispatchQueue.concurrentPerform(iterations: workers) { w in
            let ptr = UnsafePointer<UInt8>(bitPattern: rawAddr)!
            var p = roughSnap[w]
            let end = roughSnap[w + 1]
            var cnt = 0
            while p < end {
                let nl = findNewline(ptr, p, end)
                if p + 2 < nl && ptr[p] == 0x60 && ptr[p + 1] == 0x60 && ptr[p + 2] == 0x60 { cnt += 1 }
                p = (nl < end) ? nl + 1 : end
            }
            fenceSlots[w].count = cnt
        }

        var safeBounds = roughBounds
        var cumFences = 0
        for w in 1..<workers {
            cumFences += fenceSlots[w - 1].count
            var p = max(safeBounds[w - 1], roughBounds[w])
            let limit = roughBounds[w + 1]
            if (cumFences & 1) == 1 {
                while p < limit {
                    let nl = findNewline(base, p, limit)
                    let isFence = (p + 2 < nl && base[p] == 0x60 && base[p + 1] == 0x60 && base[p + 2] == 0x60)
                    p = (nl < limit) ? nl + 1 : limit
                    if isFence { break }
                }
            }
            while p < limit {
                let nl = findNewline(base, p, limit)
                if p + 2 < nl && base[p] == 0x60 && base[p + 1] == 0x60 && base[p + 2] == 0x60 {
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

        final class SliceOutput: @unchecked Sendable {
            var blocks: [Block] = []
            var lines: Int = 0
        }
        let outputs = (0..<workers).map { _ in SliceOutput() }
        let boundsSnap = safeBounds
        DispatchQueue.concurrentPerform(iterations: workers) { w in
            let s = boundsSnap[w]
            let e = boundsSnap[w + 1]
            guard s < e else { return }
            let ptr = UnsafePointer<UInt8>(bitPattern: rawAddr)!
            let (blks, lns) = indexUTF8Slice(base: ptr, start: s, end: e)
            outputs[w].blocks = blks
            outputs[w].lines = lns
        }

        let totalBlocks = outputs.reduce(0) { $0 + $1.blocks.count }
        let totalLines = outputs.reduce(0) { $0 + $1.lines }
        var merged: [Block] = []
        merged.reserveCapacity(totalBlocks)
        for slot in outputs {
            merged.append(contentsOf: slot.blocks)
            slot.blocks.removeAll(keepingCapacity: false)
        }
        return (merged, totalLines)
    }

    private nonisolated static func indexUTF8Slice(base: UnsafePointer<UInt8>, start: Int, end n: Int) -> ([Block], Int) {
        var out: [Block] = []
        out.reserveCapacity(max(64, (n - start) / 145))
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
            while p < e && base[p] >= 0x30 && base[p] <= 0x39 && digits < 6 { p += 1; digits += 1 }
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
            return isNumberedList(s, e)
        }

        while i < n {
            let lineEnd = findNewline(base, i, n)
            if isBlankLine(i, lineEnd) {
                if lineEnd < n { totalLines += 1; i = lineEnd + 1 } else { i = n }
                continue
            }
            let lineStart = i
            if lineStart + 2 < lineEnd && base[lineStart] == 0x60 && base[lineStart + 1] == 0x60 && base[lineStart + 2] == 0x60 {
                var tagStart = lineStart + 3
                var tagEnd = lineEnd
                while tagEnd > tagStart && (base[tagEnd - 1] == 0x0D || base[tagEnd - 1] == 0x20) { tagEnd -= 1 }
                while tagStart < tagEnd && base[tagStart] == 0x20 { tagStart += 1 }
                let langIdx = matchBuiltinLanguage(base, tagStart, tagEnd)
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
                while codeEnd > codeStart && (base[codeEnd - 1] == 0x0A || base[codeEnd - 1] == 0x0D) { codeEnd -= 1 }
                let len = max(0, codeEnd - codeStart)
                out.append(Block(kind: .codeBlock, langIndex: langIdx, lineCount: max(1, codeLines), byteStart: UInt32(codeStart), byteLength: UInt32(len), approxChars: UInt32(len)))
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

    private nonisolated static func buildChunkSummaryTable(for blocks: [Block]) -> [BlockChunk] {
        guard !blocks.isEmpty else { return [] }
        let chunkCount = (blocks.count + chunkSize - 1) / chunkSize
        var out: [BlockChunk] = []
        out.reserveCapacity(chunkCount)
        for c in 0..<chunkCount {
            let s = c * chunkSize
            let e = min(blocks.count, s + chunkSize)
            var h1C: Double = 0, h1N: Double = 0
            var h2C: Double = 0, h2N: Double = 0
            var h3C: Double = 0, h3N: Double = 0
            var bodyC: Double = 0, bodyN: Double = 0
            var quoteC: Double = 0, quoteN: Double = 0
            var bulletC: Double = 0, bulletN: Double = 0
            var codeLines: Double = 0, codeCnt: Double = 0, divCnt: Double = 0
            for idx in s..<e {
                let b = blocks[idx]
                let ch = Double(b.approxChars)
                switch b.kind {
                case .h1: h1C += ch; h1N += 1
                case .h2: h2C += ch; h2N += 1
                case .h3: h3C += ch; h3N += 1
                case .divider: divCnt += 1
                case .codeBlock: codeLines += Double(max(1, Int(b.lineCount))); codeCnt += 1
                case .quote: quoteC += ch; quoteN += 1
                case .bullet: bulletC += ch; bulletN += 1
                case .paragraph: bodyC += ch; bodyN += 1
                }
            }
            out.append(BlockChunk(
                startBlock: s, endBlock: e, yStart: 0, totalHeight: 0, exactSynced: false,
                h1Chars: h1C, h1Count: h1N, h2Chars: h2C, h2Count: h2N, h3Chars: h3C, h3Count: h3N,
                bodyChars: bodyC, bodyCount: bodyN, quoteChars: quoteC, quoteCount: quoteN,
                bulletChars: bulletC, bulletCount: bulletN,
                codeLineSum: codeLines, codeBlockCount: codeCnt, dividerCount: divCnt
            ))
        }
        return out
    }

    // MARK: - Double-Precision 2-Level Chunked Prefix Sums (O(N/256) Reflow + Consistent Eviction)

    @inline(__always)
    private func estimatedChunkHeight(_ ch: BlockChunk, widthPt: Float) -> Double {
        let w = Double(widthPt)
        let cpl = max(18.0, (w - 12.0) / 6.6)
        let h1Lines = max(ch.h1Count, ch.h1Chars / max(12.0, cpl * 0.66) + ch.h1Count * 0.45)
        let h2Lines = max(ch.h2Count, ch.h2Chars / max(14.0, cpl * 0.78) + ch.h2Count * 0.45)
        let h3Lines = max(ch.h3Count, ch.h3Chars / max(16.0, cpl * 0.86) + ch.h3Count * 0.45)
        let bodyLines = max(ch.bodyCount, ch.bodyChars / cpl + ch.bodyCount * 0.45)
        let quoteLines = max(ch.quoteCount, ch.quoteChars / max(14.0, cpl - 4.0) + ch.quoteCount * 0.45)
        let bulletLines = max(ch.bulletCount, ch.bulletChars / max(14.0, cpl - 3.0) + ch.bulletCount * 0.45)
        let totalBlocks = Double(ch.endBlock - ch.startBlock)
        let sum =
            h1Lines * 23.0 + ch.h1Count * 14.0 +
            h2Lines * 19.5 + ch.h2Count * 10.0 +
            h3Lines * 17.5 + ch.h3Count * 8.0 +
            bodyLines * 18.0 + ch.bodyCount * 6.0 +
            quoteLines * 17.5 + ch.quoteCount * 14.0 +
            bulletLines * 18.0 + ch.bulletCount * 5.0 +
            ch.codeLineSum * 17.0 + ch.codeBlockCount * 38.0 +
            ch.dividerCount * 14.0 +
            totalBlocks * 6.0
        return max(1.0, sum)
    }

    @inline(__always)
    private func estimatedBlockHeight(_ b: Block, widthPt: Float) -> Double {
        let w = Double(widthPt)
        let cpl = max(18.0, (w - 12.0) / 6.6)
        switch b.kind {
        case .h1:
            let lines = max(1, Int(ceil(Double(b.approxChars) / max(12.0, cpl * 0.66))))
            return Double(lines) * 23.0 + 14.0
        case .h2:
            let lines = max(1, Int(ceil(Double(b.approxChars) / max(14.0, cpl * 0.78))))
            return Double(lines) * 19.5 + 10.0
        case .h3:
            let lines = max(1, Int(ceil(Double(b.approxChars) / max(16.0, cpl * 0.86))))
            return Double(lines) * 17.5 + 8.0
        case .divider:
            return 14.0
        case .codeBlock:
            let codeCPL = max(24.0, (w - 20.0) / 6.4)
            let estWrappedLines = max(Double(max(1, Int(b.lineCount))), ceil(Double(b.approxChars) / codeCPL))
            return 28.0 + estWrappedLines * 15.5 + 10.0
        case .quote:
            let lines = max(1, Int(ceil(Double(b.approxChars) / max(14.0, cpl - 4.0))))
            return Double(lines) * 17.5 + 14.0
        case .bullet:
            let lines = max(1, Int(ceil(Double(b.approxChars) / max(14.0, cpl - 3.0))))
            return Double(lines) * 18.0 + 5.0
        case .paragraph:
            let lines = max(1, Int(ceil(Double(b.approxChars) / cpl)))
            return Double(lines) * 18.0 + 6.0
        }
    }

    @inline(__always)
    private func blockHeight(at idx: Int, widthPt: Float) -> Double {
        if let m = measuredHeights[idx] { return m }
        return estimatedBlockHeight(blocks[idx], widthPt: widthPt)
    }

    @discardableResult
    private func ensureChunkExact(_ c: Int, widthPt: Float) -> Double {
        guard c >= 0, c < chunks.count, !chunks[c].exactSynced else { return 0 }
        let ch = chunks[c]
        var exactH: Double = 0
        for idx in ch.startBlock..<ch.endBlock {
            exactH += blockHeight(at: idx, widthPt: widthPt) + 6.0
        }
        exactH = max(1.0, exactH)
        let delta = exactH - ch.totalHeight
        chunks[c].totalHeight = exactH
        chunks[c].exactSynced = true
        if abs(delta) > 0.001 {
            for k in (c + 1)..<chunks.count { chunks[k].yStart += delta }
            totalContentHeight += delta
        }
        return delta
    }

    public func recomputeChunkPrefixSums(widthPt: Float) {
        let safeW = max(180, widthPt)
        let oldScrollY = scroll.offset
        var anchorBlock = 0
        var anchorFrac: Double = 0
        if lastLayoutWidth > 0 && !blocks.isEmpty {
            let hit = locateBlock(atY: max(0, oldScrollY - 10.0), widthPt: lastLayoutWidth)
            anchorBlock = hit.blockIndex
            let oldH = blockHeight(at: anchorBlock, widthPt: lastLayoutWidth)
            anchorFrac = oldH > 1 ? max(0, min(1, (max(0, oldScrollY - 10.0) - hit.blockTopY) / oldH)) : 0
        }
        measuredHeights.removeAll(keepingCapacity: true)
        lastAnchoredChunk = -1
        var y: Double = 0
        for c in 0..<chunks.count {
            chunks[c].yStart = y
            chunks[c].exactSynced = false
            let chH = estimatedChunkHeight(chunks[c], widthPt: safeW)
            chunks[c].totalHeight = chH
            y += chH
        }
        totalContentHeight = y
        lastLayoutWidth = safeW

        if isPinnedToBottom && !scroll.isGestureActive && !chunks.isEmpty {
            ensureChunkExact(chunks.count - 1, widthPt: safeW)
            scroll.updateExtents(content: 10.0 + totalContentHeight + 24.0, viewport: activeViewportHeight)
            scroll.snapTo(scroll.maxOffset)
        } else if anchorBlock < blocks.count && oldScrollY > 1 && !scroll.isGestureActive {
            let newTop = blockTopY(for: anchorBlock, widthPt: safeW)
            let newH = blockHeight(at: anchorBlock, widthPt: safeW)
            scroll.updateExtents(content: 10.0 + totalContentHeight + 24.0, viewport: activeViewportHeight)
            scroll.snapTo(10.0 + newTop + anchorFrac * newH)
        }
    }

    public func locateBlock(atY y: Double, widthPt: Float) -> (blockIndex: Int, blockTopY: Double) {
        return locateBlockInternal(atY: y, widthPt: widthPt, compensateScroll: false)
    }

    /// Resolves the visible chunk before freezing `frameScrollY`, compensating `scroll.offset`
    /// when scrolling backward across a previously unresolved chunk so the visible block never jumps forward!
    private func locateBlockInternal(atY y: Double, widthPt: Float, compensateScroll: Bool) -> (blockIndex: Int, blockTopY: Double) {
        guard !chunks.isEmpty, !blocks.isEmpty else { return (0, 0) }
        var clampedY = max(0, y)
        var lo = 0, hi = chunks.count - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if chunks[mid + 1].yStart <= clampedY { lo = mid + 1 } else { hi = mid }
        }
        func syncChunk(_ c: Int) {
            guard !chunks[c].exactSynced else { return }
            let oldEnd = chunks[c].yStart + chunks[c].totalHeight
            let enteringFromBelow = (lastAnchoredChunk > c) || ((oldEnd - clampedY) < chunks[c].totalHeight * 0.5)
            let delta = ensureChunkExact(c, widthPt: widthPt)
            if compensateScroll && enteringFromBelow && abs(delta) > 0.001 && !isAutoScrubbing && !isDraggingThumb && !isPinnedToBottom {
                scroll.offset = max(0, scroll.offset + delta)
                clampedY = max(0, clampedY + delta)
                scroll.updateExtents(content: 10.0 + totalContentHeight + 24.0, viewport: activeViewportHeight)
            }
        }
        syncChunk(lo)
        // Revalidate chunk selection if ensureChunkExact shifted boundaries!
        while lo + 1 < chunks.count && clampedY >= chunks[lo].yStart + chunks[lo].totalHeight {
            lo += 1
            syncChunk(lo)
        }
        while lo > 0 && clampedY < chunks[lo].yStart {
            lo -= 1
            syncChunk(lo)
        }
        let ch = chunks[lo]
        var curY = ch.yStart
        for idx in ch.startBlock..<ch.endBlock {
            let h = blockHeight(at: idx, widthPt: widthPt)
            if curY + h + 6.0 > clampedY || idx == ch.endBlock - 1 { return (idx, curY) }
            curY += h + 6.0
        }
        return (ch.startBlock, ch.yStart)
    }

    public func blockTopY(for blockIndex: Int, widthPt: Float) -> Double {
        guard !chunks.isEmpty, blockIndex >= 0, blockIndex < blocks.count else { return 0 }
        let c = min(chunks.count - 1, blockIndex / Self.chunkSize)
        ensureChunkExact(c, widthPt: widthPt)
        var curY = chunks[c].yStart
        for idx in chunks[c].startBlock..<blockIndex {
            curY += blockHeight(at: idx, widthPt: widthPt) + 6.0
        }
        return curY
    }

    /// Authoritative height patch + consistent eviction!
    /// Whenever a far-away block is evicted from `measuredHeights`, its chunk's delta is cleanly reverted
    /// and subsequent chunk prefix sums stay 100% consistent (zero cumulative drift on revisit!).
    @discardableResult
    public func patchMeasuredHeight(blockIndex: Int, exactH: Double, widthPt: Float) -> Double {
        let oldH = blockHeight(at: blockIndex, widthPt: widthPt)
        let delta = exactH - oldH
        guard abs(delta) > 0.25 else { return 0 }
        let c = blockIndex / Self.chunkSize
        if c < chunks.count {
            ensureChunkExact(c, widthPt: widthPt)
            measuredHeights[blockIndex] = exactH
            chunks[c].totalHeight = max(16.0, chunks[c].totalHeight + delta)
            for k in (c + 1)..<chunks.count { chunks[k].yStart += delta }
            totalContentHeight += delta
        }
        if measuredHeights.count > 1024 {
            evictDistantMeasurements(keepingNear: blockIndex, widthPt: widthPt)
        }
        return delta
    }

    /// Reverts evicted measurements' deltas in affected chunks and rebuilds prefix sums cleanly
    /// while preserving the active anchor's document offset invariant!
    public func evictDistantMeasurements(keepingNear centerBlock: Int, widthPt: Float) {
        var affectedChunks = Set<Int>()
        var retainedChunks = Set<Int>()
        var kept: [Int: Double] = [:]
        kept.reserveCapacity(512)
        for (idx, h) in measuredHeights {
            if abs(idx - centerBlock) < 384 {
                kept[idx] = h
                retainedChunks.insert(idx / Self.chunkSize)
            } else {
                affectedChunks.insert(idx / Self.chunkSize)
            }
        }
        guard !affectedChunks.isEmpty else { return }
        measuredHeights = kept

        let anchorChunk = centerBlock / Self.chunkSize
        let oldAnchorY = anchorChunk < chunks.count ? chunks[anchorChunk].yStart : 0

        for c in affectedChunks where c < chunks.count {
            if retainedChunks.contains(c) {
                // Partially evicted chunk still holds retained measurements -> rebuild from exact block sum!
                let ch = chunks[c]
                var exactH: Double = 0
                for idx in ch.startBlock..<ch.endBlock {
                    exactH += blockHeight(at: idx, widthPt: widthPt) + 6.0
                }
                chunks[c].totalHeight = max(1.0, exactH)
                chunks[c].exactSynced = true
            } else {
                chunks[c].exactSynced = false
                chunks[c].totalHeight = estimatedChunkHeight(chunks[c], widthPt: widthPt)
            }
        }
        var y: Double = 0
        for c in 0..<chunks.count {
            chunks[c].yStart = y
            y += chunks[c].totalHeight
        }
        totalContentHeight = y

        // Compensate scroll offset if evicted chunks were above the current viewport!
        if isPinnedToBottom && !scroll.isGestureActive {
            scroll.updateExtents(content: 10.0 + totalContentHeight + 24.0, viewport: activeViewportHeight)
            scroll.snapTo(scroll.maxOffset)
        } else if anchorChunk < chunks.count {
            let shift = chunks[anchorChunk].yStart - oldAnchorY
            if abs(shift) > 0.001 && !isAutoScrubbing && !isDraggingThumb {
                scroll.offset = max(0, scroll.offset + shift)
            }
        }
    }

    /// Zero-copy UTF-8 decode directly off the `mmap` buffer with bounded incremental FIFO cache.
    public func decodeBlock(_ index: Int) -> String {
        if let cached = decodedCache[index] { return cached }
        guard let mapped = mappedBuffer, index >= 0, index < blocks.count else { return "" }
        let b = blocks[index]
        let start = Int(b.byteStart)
        let len = min(max(0, mapped.byteCount - start), Int(b.byteLength))
        guard len > 0 else { return "" }
        let slice = UnsafeBufferPointer(start: mapped.baseAddress.advanced(by: start), count: len)
        let str = String(decoding: slice, as: UTF8.self)
        if decodedCache.count >= 256 && !decodedOrder.isEmpty {
            let dropCount = min(64, decodedOrder.count)
            for k in decodedOrder.prefix(dropCount) { decodedCache.removeValue(forKey: k) }
            decodedOrder.removeFirst(dropCount)
        }
        decodedCache[index] = str
        decodedOrder.append(index)
        return str
    }

    // MARK: - Controls, Physics Step & Exact Grab-Offset Fast-Scrubber (Strict 0 Hz Idle!)

    public func jumpToFraction(_ fraction: Double) {
        let clamped = max(0.0, min(1.0, fraction))
        if !isLoaded {
            pendingScrollFraction = clamped
            return
        }
        isAutoScrubbing = false
        lastAnchoredChunk = -1
        // Pin to bottom ONLY on exact 1.0 (End), never a document-relative threshold!
        isPinnedToBottom = (clamped >= 1.0 - 1e-12)
        let safeW = lastLayoutWidth > 0 ? lastLayoutWidth : 340.0
        if isPinnedToBottom && !chunks.isEmpty {
            ensureChunkExact(chunks.count - 1, widthPt: safeW)
        }
        let contentH = 10.0 + totalContentHeight + 24.0
        scroll.updateExtents(content: contentH, viewport: activeViewportHeight)
        scroll.snapTo(isPinnedToBottom ? scroll.maxOffset : clamped * scroll.maxOffset)
    }

    public func handleAction(id: String) -> Bool {
        switch id {
        case "ios_md_top":
            jumpToFraction(0.0)
            return true
        case "ios_md_mid":
            jumpToFraction(0.5)
            return true
        case "ios_md_end":
            jumpToFraction(1.0)
            return true
        case "ios_md_scrub":
            isAutoScrubbing.toggle()
            if isAutoScrubbing { isPinnedToBottom = false }
            return true
        default:
            return false
        }
    }

    public func beginThumbScrub(at pointPt: CGPoint) {
        isAutoScrubbing = false
        isDraggingThumb = true
        scroll.velocity = 0
        // Use the active-drag thumb height (44pt) to compute travel AND preserve exact captured offset on zero-displacement moves!
        let activeThumbH = min(scrubTrackRect.height * 0.6, 44.0)
        thumbGrabTravel = max(1.0, scrubTrackRect.height - activeThumbH)
        if !scrubThumbRect.isEmpty && scrubThumbRect.insetBy(dx: -16, dy: -8).contains(pointPt) {
            thumbGrabStartY = pointPt.y
            thumbGrabStartFrac = scrollFraction
            thumbGrabStartOffset = scroll.offset
            thumbGrabStartPinned = isPinnedToBottom
        } else {
            let frac = Double(max(0.0, min(1.0, (pointPt.y - scrubTrackRect.minY - activeThumbH * 0.5) / thumbGrabTravel)))
            thumbGrabStartY = pointPt.y
            thumbGrabStartFrac = frac
            applyScrubFraction(frac, pinBottom: frac >= 1.0 - 1e-12)
            thumbGrabStartOffset = scroll.offset
            thumbGrabStartPinned = isPinnedToBottom
        }
    }

    public func updateThumbScrub(at pointPt: CGPoint) {
        guard isDraggingThumb, scrubTrackRect.height > 10 else { return }
        let dy = pointPt.y - thumbGrabStartY
        // Zero-displacement move restores exact captured offset AND pin state everywhere (including near End!)
        if abs(dy) < 0.01 {
            isPinnedToBottom = thumbGrabStartPinned
            scroll.offset = max(0, min(scroll.maxOffset, thumbGrabStartOffset))
            return
        }
        let deltaFrac = Double(dy) / Double(max(1.0, thumbGrabTravel))
        let frac = max(0.0, min(1.0, thumbGrabStartFrac + deltaFrac))
        let reachedEnd = (dy > 0 && frac >= 1.0 - 1e-12)
        applyScrubFraction(frac, pinBottom: reachedEnd)
    }

    private func applyScrubFraction(_ frac: Double, pinBottom: Bool) {
        lastAnchoredChunk = -1
        isPinnedToBottom = pinBottom
        if isPinnedToBottom && !chunks.isEmpty {
            ensureChunkExact(chunks.count - 1, widthPt: max(180, lastLayoutWidth))
            scroll.updateExtents(content: 10.0 + totalContentHeight + 24.0, viewport: activeViewportHeight)
        }
        scroll.snapTo(isPinnedToBottom ? scroll.maxOffset : frac * scroll.maxOffset)
    }

    public func endThumbScrub() {
        isDraggingThumb = false
    }

    public func handleTouchScroll(deltaY: Float, began: Bool, ended: Bool, releaseVelocityY: Float = 0) {
        if began {
            isAutoScrubbing = false
            scroll.applyDelta(0, isGestureBegan: true, isGestureEnded: false)
        } else if ended {
            scroll.applyDelta(0, isGestureBegan: false, isGestureEnded: true)
            scroll.velocity = abs(releaseVelocityY) > 60 ? Double(releaseVelocityY) : 0
            if scroll.velocity < -10 { isPinnedToBottom = false }
        } else {
            if deltaY < 0 { isPinnedToBottom = false }
            scroll.applyDelta(Double(deltaY), isGestureBegan: false, isGestureEnded: false)
        }
    }

    public func step(dt: Float) -> Bool {
        var active = false
        if isAutoScrubbing && isLoaded && scroll.maxOffset > 10 {
            scrubPhase = (scrubPhase + Double(dt) * 0.28).truncatingRemainder(dividingBy: 1.0)
            let wave = 0.5 - 0.5 * cos(scrubPhase * Double.pi * 2.0)
            scroll.snapTo(wave * scroll.maxOffset)
            active = true
        } else if scroll.step(dt: dt) {
            active = true
        }
        return active
    }

    // MARK: - Inline Rich Text & Syntax-Aware Wrapped Code Blocks

    private func parseInlineSpans(_ input: String) -> [InlineSpan] {
        var spans: [InlineSpan] = []
        let chars = Array(input)
        let n = chars.count
        var i = 0
        var plain = ""
        func flush() {
            if !plain.isEmpty {
                spans.append(InlineSpan(text: plain, style: .regular))
                plain.removeAll(keepingCapacity: true)
            }
        }
        while i < n {
            if chars[i] == "[" {
                var cb = i + 1
                while cb < n && chars[cb] != "]" && chars[cb] != "\n" { cb += 1 }
                if cb + 1 < n && chars[cb] == "]" && chars[cb + 1] == "(" {
                    var cp = cb + 2
                    while cp < n && chars[cp] != ")" && chars[cp] != "\n" { cp += 1 }
                    if cp < n && chars[cp] == ")" && cb > i + 1 {
                        flush()
                        spans.append(InlineSpan(text: String(chars[(i + 1)..<cb]), style: .link))
                        i = cp + 1
                        continue
                    }
                }
            }
            if chars[i] == "`" {
                var j = i + 1
                while j < n && chars[j] != "`" { j += 1 }
                if j < n && j > i + 1 {
                    flush()
                    spans.append(InlineSpan(text: String(chars[(i + 1)..<j]), style: .code))
                    i = j + 1
                    continue
                }
            }
            if i + 1 < n && chars[i] == "*" && chars[i + 1] == "*" {
                var j = i + 2
                while j + 1 < n && !(chars[j] == "*" && chars[j + 1] == "*") { j += 1 }
                if j + 1 < n && j > i + 2 {
                    flush()
                    spans.append(InlineSpan(text: String(chars[(i + 2)..<j]), style: .bold))
                    i = j + 2
                    continue
                }
            }
            if chars[i] == "*" && (i + 1 < n && chars[i + 1] != " ") {
                var j = i + 1
                while j < n && chars[j] != "*" { j += 1 }
                if j < n && j > i + 1 {
                    flush()
                    spans.append(InlineSpan(text: String(chars[(i + 1)..<j]), style: .italic))
                    i = j + 1
                    continue
                }
            }
            plain.append(chars[i])
            i += 1
        }
        flush()
        return spans
    }

    private func inlineAtoms(for blockIndex: Int, text: String, sizePt: CGFloat, atlas: GlyphAtlas) -> [InlineAtom] {
        let key = InlineAtomKey(blockIndex: blockIndex, sizeTenths: Int((sizePt * 10).rounded()))
        if let cached = inlineAtomCache[key] { return cached }
        var atoms: [InlineAtom] = []
        for sp in parseInlineSpans(text) {
            if sp.style == .code {
                let w = Float(atlas.measureWidth(text: sp.text, role: .monoMedium, sizePt: max(9.5, sizePt - 1.0))) + 10.0
                atoms.append(InlineAtom(text: sp.text, style: .code, widthPt: w))
                continue
            }
            let role: FontRole = switch sp.style {
            case .bold: .semibold
            case .italic: .italic
            case .link: .medium
            default: .regular
            }
            var cur = ""
            for ch in sp.text {
                if ch == " " || ch == "\n" {
                    if !cur.isEmpty {
                        atoms.append(InlineAtom(text: cur, style: sp.style, widthPt: Float(atlas.measureWidth(text: cur, role: role, sizePt: sizePt))))
                        cur.removeAll(keepingCapacity: true)
                    }
                    atoms.append(InlineAtom(text: " ", style: sp.style, widthPt: Float(atlas.measureWidth(text: " ", role: role, sizePt: sizePt))))
                } else {
                    cur.append(ch)
                }
            }
            if !cur.isEmpty {
                atoms.append(InlineAtom(text: cur, style: sp.style, widthPt: Float(atlas.measureWidth(text: cur, role: role, sizePt: sizePt))))
            }
        }
        if inlineAtomCache.count >= 256 && !inlineAtomOrder.isEmpty {
            let dropCount = min(64, inlineAtomOrder.count)
            for k in inlineAtomOrder.prefix(dropCount) { inlineAtomCache.removeValue(forKey: k) }
            inlineAtomOrder.removeFirst(dropCount)
        }
        inlineAtomCache[key] = atoms
        inlineAtomOrder.append(key)
        return atoms
    }

    private static let syntaxKeywords: Set<String> = [
        "let", "var", "func", "for", "in", "if", "else", "return", "struct", "class", "enum",
        "interface", "function", "const", "export", "import", "def", "and", "or", "all", "float",
        "float4", "number", "boolean", "string", "true", "false"
    ]

    /// Syntax-aware wrapping so 100% of every code block is accessible on narrow portrait screens with ZERO truncation!
    private func cachedWrappedCode(for blockIndex: Int, raw: String, maxLineWidthPt: Float, atlas: GlyphAtlas) -> CachedCodeBlock {
        let bucket = max(60, Int((maxLineWidthPt / 4.0).rounded()) * 4)
        let key = WrappedCodeCacheKey(blockIndex: blockIndex, widthBucket: bucket)
        if let cached = syntaxCache[key] { return cached }

        let rawLines = raw.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var wrapped: [[SyntaxToken]] = []
        wrapped.reserveCapacity(rawLines.count + 2)
        let indentTok = SyntaxToken(text: "  ", kind: .punctuation)
        let indentW = Float(atlas.measureWidth(text: "  ", role: .mono, sizePt: 10.5))

        for line in rawLines {
            let toks = lexCodeLine(line)
            if toks.isEmpty {
                wrapped.append([])
                continue
            }
            var curLine: [SyntaxToken] = []
            var curW: Float = 0
            for tok in toks {
                let tw = Float(atlas.measureWidth(text: tok.text, role: .mono, sizePt: 10.5))
                if curW > 0 && curW + tw > maxLineWidthPt {
                    wrapped.append(curLine)
                    curLine = [indentTok]
                    curW = indentW
                }
                if curW + tw <= maxLineWidthPt {
                    curLine.append(tok)
                    curW += tw
                } else {
                    // Split long tokens at spaces first, then measured character boundaries so ZERO characters clip!
                    let words = tok.text.split(separator: " ", omittingEmptySubsequences: false)
                    for (wi, wSlice) in words.enumerated() {
                        let piece = (wi == 0 ? "" : " ") + String(wSlice)
                        let pw = Float(atlas.measureWidth(text: piece, role: .mono, sizePt: 10.5))
                        if curW > indentW && curW + pw > maxLineWidthPt {
                            wrapped.append(curLine)
                            curLine = [indentTok]
                            curW = indentW
                        }
                        if curW + pw <= maxLineWidthPt {
                            curLine.append(SyntaxToken(text: piece, kind: tok.kind))
                            curW += pw
                        } else {
                            // Measured character-boundary wrap for long identifiers, URLs, strings, and Unicode!
                            var seg = ""
                            var segW: Float = 0
                            for ch in piece {
                                let s = String(ch)
                                let cw = Float(atlas.measureWidth(text: s, role: .mono, sizePt: 10.5))
                                if !seg.isEmpty && curW + segW + cw > maxLineWidthPt {
                                    curLine.append(SyntaxToken(text: seg, kind: tok.kind))
                                    wrapped.append(curLine)
                                    curLine = [indentTok]
                                    curW = indentW
                                    seg = s
                                    segW = cw
                                } else {
                                    seg.append(ch)
                                    segW += cw
                                }
                            }
                            if !seg.isEmpty {
                                curLine.append(SyntaxToken(text: seg, kind: tok.kind))
                                curW += segW
                            }
                        }
                    }
                }
            }
            if !curLine.isEmpty { wrapped.append(curLine) }
        }

        let cb = CachedCodeBlock(wrappedLines: wrapped)
        if syntaxCache.count >= 128 && !syntaxOrder.isEmpty {
            let dropCount = min(32, syntaxOrder.count)
            for k in syntaxOrder.prefix(dropCount) { syntaxCache.removeValue(forKey: k) }
            syntaxOrder.removeFirst(dropCount)
        }
        syntaxCache[key] = cb
        syntaxOrder.append(key)
        return cb
    }

    /// Exposes the exact wrapped code lines for unit testing long identifiers, URLs, strings, and Unicode.
    public func wrapCodeForTesting(raw: String, maxLineWidthPt: Float, atlas: GlyphAtlas) -> [String] {
        let widthBucket = max(80, Int((maxLineWidthPt / 4.0).rounded()) * 4)
        syntaxCache.removeValue(forKey: WrappedCodeCacheKey(blockIndex: -1, widthBucket: widthBucket))
        let cb = cachedWrappedCode(for: -1, raw: raw, maxLineWidthPt: maxLineWidthPt, atlas: atlas)
        return cb.wrappedLines.map { line in line.map { $0.text }.joined() }
    }

    private func lexCodeLine(_ line: String) -> [SyntaxToken] {
        var out: [SyntaxToken] = []
        let chars = Array(line)
        let n = chars.count
        var i = 0
        while i < n {
            if chars[i] == "/" && i + 1 < n && chars[i + 1] == "/" {
                out.append(SyntaxToken(text: String(chars[i..<n]), kind: .comment))
                break
            }
            if chars[i] == "#" {
                out.append(SyntaxToken(text: String(chars[i..<n]), kind: .comment))
                break
            }
            if chars[i] == "\"" || chars[i] == "'" || chars[i] == "`" {
                let q = chars[i]
                var j = i + 1
                while j < n && chars[j] != q {
                    if chars[j] == "\\" && j + 1 < n { j += 2 } else { j += 1 }
                }
                if j < n { j += 1 }
                out.append(SyntaxToken(text: String(chars[i..<j]), kind: .string))
                i = j
                continue
            }
            if chars[i].isNumber {
                var j = i + 1
                while j < n && (chars[j].isNumber || chars[j] == "." || chars[j] == "_") { j += 1 }
                out.append(SyntaxToken(text: String(chars[i..<j]), kind: .number))
                i = j
                continue
            }
            if chars[i].isLetter || chars[i] == "_" {
                var j = i + 1
                while j < n && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                let word = String(chars[i..<j])
                let kind: SyntaxTokenKind
                if Self.syntaxKeywords.contains(word) {
                    kind = .keyword
                } else if word.first?.isUppercase == true {
                    kind = .type
                } else if j < n && chars[j] == "(" {
                    kind = .call
                } else {
                    kind = .identifier
                }
                out.append(SyntaxToken(text: word, kind: kind))
                i = j
                continue
            }
            var j = i + 1
            while j < n && !chars[j].isLetter && !chars[j].isNumber && chars[j] != "_" && chars[j] != "\"" && chars[j] != "'" && chars[j] != "`" && chars[j] != "#" && !(chars[j] == "/" && j + 1 < n && chars[j + 1] == "/") {
                j += 1
            }
            out.append(SyntaxToken(text: String(chars[i..<j]), kind: .punctuation))
            i = j
        }
        return out
    }

    // MARK: - Compact Mobile Scene Rendering (Portrait & Landscape · Dark & Light WCAG AA)

    /// Generic visual theme for compact mobile Markdown rendering (defaults to modern Light/Dark).
    public struct MobileTheme: Sendable {
        public var cardIsLight: Bool
        public var isMonochrome: Bool
        public var useContinuousCorners: Bool
        public var softShadow: Bool
        public var edgeToEdge: Bool
        public var paperFill: SIMD4<Float>
        public var paperBorder: SIMD4<Float>
        public var paperRadius: Float
        public var paperBorderW: Float

        public init(
            cardIsLight: Bool,
            isMonochrome: Bool = false,
            useContinuousCorners: Bool = true,
            softShadow: Bool = true,
            edgeToEdge: Bool = false,
            paperFill: SIMD4<Float>,
            paperBorder: SIMD4<Float>,
            paperRadius: Float = 16,
            paperBorderW: Float = 0.75
        ) {
            self.cardIsLight = cardIsLight
            self.isMonochrome = isMonochrome
            self.useContinuousCorners = useContinuousCorners
            self.softShadow = softShadow
            self.edgeToEdge = edgeToEdge
            self.paperFill = paperFill
            self.paperBorder = paperBorder
            self.paperRadius = paperRadius
            self.paperBorderW = paperBorderW
        }

        public static func modern(isLightMode: Bool) -> MobileTheme {
            MobileTheme(
                cardIsLight: isLightMode,
                paperFill: isLightMode ? SIMD4(0.992, 0.992, 0.996, 0.98) : SIMD4(0.105, 0.112, 0.132, 0.98),
                paperBorder: isLightMode ? SIMD4(0, 0, 0, 0.10) : SIMD4(1, 1, 1, 0.12),
                paperRadius: 16,
                paperBorderW: 0.75
            )
        }
    }

    public func buildCompactMobileScene(
        ctx: RenderContext,
        viewport: CGRect,
        isLightMode: Bool,
        theme: MobileTheme? = nil,
        horizontalSafeInsetLeft: CGFloat = 0,
        horizontalSafeInsetRight: CGFloat = 0
    ) {
        viewportRect = viewport
        if lastAtlas !== ctx.atlas {
            lastAtlas = ctx.atlas
            inlineAtomCache.removeAll(keepingCapacity: true)
            inlineAtomOrder.removeAll(keepingCapacity: true)
            syntaxCache.removeAll(keepingCapacity: true)
            syntaxOrder.removeAll(keepingCapacity: true)
        }

        let th = theme ?? .modern(isLightMode: isLightMode)
        let isMono = th.isMonochrome
        let cardIsLight = th.cardIsLight

        let padL: CGFloat = th.edgeToEdge ? horizontalSafeInsetLeft : max(12, horizontalSafeInsetLeft + 6)
        let padR: CGFloat = th.edgeToEdge ? horizontalSafeInsetRight : max(12, horizontalSafeInsetRight + 6)
        let cardR = CGRect(
            x: viewport.minX + padL,
            y: viewport.minY,
            width: max(120, viewport.width - padL - padR),
            height: max(1, viewport.height)
        )
        guard cardR.height >= 24 else {
            scrubTrackRect = .zero
            scrubThumbRect = .zero
            scrubHitRect = .zero
            return
        }

        let paperFill = th.paperFill
        let paperBorder = th.paperBorder
        let paperRadius = th.paperRadius
        let paperBorderW = th.paperBorderW

        if th.softShadow {
            ctx.addSoftShadow(cardR, radiusPt: paperRadius, sigmaPt: 14, offsetYPt: 5, color: SIMD4(0, 0, 0, isLightMode ? 0.08 : 0.30))
        }
        ctx.addRect(cardR, radiusPt: paperRadius, fill: paperFill, border: paperBorder, borderWidthPt: paperBorderW, continuous: th.useContinuousCorners, bypassStyleTransform: true)

        let priInk: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.06, 0.07, 0.10, 0.98) : SIMD4(0.95, 0.96, 0.99, 0.98))
        let secInk: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.20, 0.23, 0.29, 0.96) : SIMD4(0.78, 0.81, 0.88, 0.96))
        let accentInk: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.0, 0.34, 0.76, 1.0) : SIMD4(0.42, 0.78, 1.0, 1.0))
        let codeBg: SIMD4<Float> = isMono
            ? SIMD4(1, 1, 1, 1)
            : (cardIsLight ? SIMD4(0.945, 0.953, 0.968, 1.0) : SIMD4(0.068, 0.074, 0.094, 1.0))
        let codeBord: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0, 0, 0, 0.12) : SIMD4(1, 1, 1, 0.12))
        let chipBg: SIMD4<Float> = isMono
            ? SIMD4(1, 1, 1, 1)
            : (cardIsLight ? SIMD4(0.90, 0.92, 0.95, 1.0) : SIMD4(0.18, 0.20, 0.26, 1.0))
        let quoteBg: SIMD4<Float> = isMono
            ? SIMD4(1, 1, 1, 1)
            : (cardIsLight ? SIMD4(0.94, 0.96, 0.99, 1.0) : SIMD4(0.13, 0.15, 0.20, 1.0))

        if !isLoaded {
            let msg: String = {
                switch loadState {
                case .failed(let err): return err
                default: return "Indexing 100.0 MB read-only mmap corpus..."
                }
            }()
            let mw = Float(ctx.atlas.measureWidth(text: msg, role: .semibold, sizePt: 13.0))
            ctx.drawText(msg, xPt: Float(cardR.midX) - mw * 0.5, yPt: Float(cardR.midY - 12), role: .semibold, sizePt: 13.0, color: priInk, maxWidthPt: cardR.width - 28, clipPt: cardR)
            let sub = "Zero-copy POSIX mmap · NEON memchr · Double prefix sums"
            let sw = Float(ctx.atlas.measureWidth(text: sub, role: .regular, sizePt: 11.0))
            ctx.drawText(sub, xPt: Float(cardR.midX) - sw * 0.5, yPt: Float(cardR.midY + 10), role: .regular, sizePt: 11.0, color: secInk, maxWidthPt: cardR.width - 28, clipPt: cardR)
            scrubTrackRect = .zero
            scrubThumbRect = .zero
            scrubHitRect = .zero
            return
        }

        let listClip = cardR.insetBy(dx: 1, dy: 1)
        activeViewportHeight = max(80.0, Double(listClip.height))
        let scrubTrackW: CGFloat = 18
        let contentX = Float(listClip.minX + 12)
        let contentW = max(140.0, Float(listClip.width - scrubTrackW - 22))

        if abs(contentW - lastLayoutWidth) > 2.0 {
            recomputeChunkPrefixSums(widthPt: contentW)
        }
        let topPad: Double = 10.0
        scroll.updateExtents(content: topPad + totalContentHeight + 24.0, viewport: activeViewportHeight)

        // Phase 1: Pre-draw anchor / bottom-pin reconciliation (ZERO mid-frame scroll origin mutation; preserves active touch gestures!)
        if isPinnedToBottom && !scroll.isGestureActive && !chunks.isEmpty {
            // Reconcile final visible tail blocks so End == 100% stays pinned across measurements & redraws!
            ensureChunkExact(chunks.count - 1, widthPt: contentW)
            let tailStart = max(0, blocks.count - 12)
            for idx in tailStart..<blocks.count {
                let exactH = measureExactBlockHeight(ctx: ctx, blockIndex: idx, widthPt: contentW)
                _ = patchMeasuredHeight(blockIndex: idx, exactH: exactH, widthPt: contentW)
            }
            scroll.updateExtents(content: topPad + totalContentHeight + 24.0, viewport: activeViewportHeight)
            scroll.snapTo(scroll.maxOffset)
        } else {
            let preHit = locateBlockInternal(atY: max(0, scroll.offset - topPad), widthPt: contentW, compensateScroll: true)
            let preFirstY = Double(listClip.minY) + topPad + preHit.blockTopY - scroll.offset
            if preFirstY < Double(listClip.minY) - 0.5 && preHit.blockIndex < blocks.count {
                let oldH = max(1.0, blockHeight(at: preHit.blockIndex, widthPt: contentW))
                let aboveFrac = max(0.0, min(1.0, (Double(listClip.minY) - preFirstY) / oldH))
                let exactFirstH = measureExactBlockHeight(ctx: ctx, blockIndex: preHit.blockIndex, widthPt: contentW)
                let d = patchMeasuredHeight(blockIndex: preHit.blockIndex, exactH: exactFirstH, widthPt: contentW)
                if abs(d) > 0.001 && !isAutoScrubbing && !isDraggingThumb {
                    scroll.offset = max(0, scroll.offset + d * aboveFrac)
                }
                scroll.updateExtents(content: topPad + totalContentHeight + 24.0, viewport: activeViewportHeight)
            }
        }

        // Phase 2: Freeze `frameScrollY` for the entire draw pass so every visible block shares ONE exact origin!
        let frameScrollY = scroll.offset
        let firstHit = locateBlock(atY: max(0, frameScrollY - topPad), widthPt: contentW)
        lastAnchoredChunk = firstHit.blockIndex / Self.chunkSize
        var idx = firstHit.blockIndex
        var docY = firstHit.blockTopY
        let bottomLimit = Double(listClip.maxY) + 16.0
        let firstDrawnIdx = idx
        var lastDrawnIdx = idx
        var drawnVisibleCount = 0

        while idx < blocks.count {
            // Subtract `frameScrollY` in Double FIRST, then cast small screen-local delta to Float!
            let screenYD = Double(listClip.minY) + topPad + (docY - frameScrollY)
            if screenYD > bottomLimit { break }
            let b = blocks[idx]
            let raw = decodeBlock(idx)
            let measuredH = renderBlock(
                ctx: ctx,
                blockIndex: idx,
                block: b,
                rawText: raw,
                xPt: contentX,
                yPt: Float(screenYD),
                widthPt: contentW,
                clipPt: listClip,
                isMonochrome: isMono,
                cardIsLight: cardIsLight,
                priInk: priInk,
                secInk: secInk,
                accentInk: accentInk,
                codeBg: codeBg,
                codeBord: codeBord,
                chipBg: chipBg,
                quoteBg: quoteBg
            )
            // Patch height for subsequent frames WITHOUT mutating `frameScrollY` mid-frame!
            _ = patchMeasuredHeight(blockIndex: idx, exactH: Double(measuredH), widthPt: contentW)

            if screenYD + Double(measuredH) > Double(listClip.minY) && screenYD < Double(listClip.maxY) {
                drawnVisibleCount += 1
            }
            docY += Double(measuredH) + 6.0
            lastDrawnIdx = idx + 1
            idx += 1
        }
        scroll.updateExtents(content: topPad + totalContentHeight + 24.0, viewport: activeViewportHeight)
        if isPinnedToBottom && !scroll.isGestureActive {
            scroll.snapTo(scroll.maxOffset)
        }

        lastDrawnBlockCount = drawnVisibleCount
        lastVisibleBlockRange = firstDrawnIdx..<max(firstDrawnIdx, lastDrawnIdx)
        if drawnVisibleCount == 0 && !blocks.isEmpty {
            blankFrameCount += 1
        }

        // Tactile Full-Height Right-Edge Fast-Scrubber (exact grab offset preserved, reaches true 1.0!)
        let trackR = CGRect(x: listClip.maxX - 11, y: listClip.minY + 8, width: 6, height: max(28, listClip.height - 16))
        scrubTrackRect = trackR
        scrubHitRect = CGRect(x: listClip.maxX - 30, y: listClip.minY, width: 32, height: listClip.height)

        let trackFill: SIMD4<Float> = isMono
            ? SIMD4(1, 1, 1, 1)
            : (cardIsLight ? SIMD4(0, 0, 0, isDraggingThumb ? 0.14 : 0.08) : SIMD4(1, 1, 1, isDraggingThumb ? 0.16 : 0.08))
        ctx.addRect(trackR, radiusPt: isMono ? 0 : 3, fill: trackFill, border: isMono ? SIMD4(0, 0, 0, 1) : .zero, borderWidthPt: isMono ? 1.0 : 0, clipPt: listClip, layer: .cardOverlays, bypassStyleTransform: true)

        let frac = CGFloat(scrollFraction)
        let thumbH: CGFloat = min(trackR.height * 0.6, isDraggingThumb ? 44 : 34)
        let thumbW: CGFloat = isDraggingThumb ? 8 : 6
        let thumbY = trackR.minY + frac * max(0, trackR.height - thumbH)
        let thumbR = CGRect(x: trackR.midX - thumbW * 0.5, y: thumbY, width: thumbW, height: thumbH)
        scrubThumbRect = thumbR
        let thumbCol: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (isDraggingThumb ? accentInk : (cardIsLight ? SIMD4(0.18, 0.22, 0.30, 0.64) : SIMD4(0.84, 0.88, 0.96, 0.64)))
        ctx.addRect(thumbR, radiusPt: isMono ? 0 : Float(thumbW * 0.5), fill: thumbCol, clipPt: listClip, layer: .cardOverlays, bypassStyleTransform: true)
        ctx.registerHit(HitRegion(id: "ios_md_scrubber", rectPt: scrubHitRect, clipRectPt: listClip, zOrder: 40, role: .slider, label: "100 MB Markdown Fast Scrubber", value: String(format: "%.0f%%", scrollFraction * 100)))

        if isDraggingThumb || isAutoScrubbing {
            let pct = Int((scrollFraction * 100.0).rounded())
            let blkK = firstDrawnIdx / 1000
            let badge = "Blk \(blkK)k / \(blocks.count / 1000)k · \(pct)%"
            let bw = CGFloat(ctx.atlas.measureWidth(text: badge, role: .monoMedium, sizePt: 10.5)) + 18
            let by = max(listClip.minY + 6, min(listClip.maxY - 30, thumbR.midY - 12))
            let br = CGRect(x: trackR.minX - bw - 8, y: by, width: bw, height: 24)
            let bFill = isMono ? SIMD4<Float>(0, 0, 0, 1) : (cardIsLight ? SIMD4<Float>(0.10, 0.12, 0.18, 0.94) : SIMD4<Float>(0.94, 0.96, 1.0, 0.94))
            let bInk = isMono ? SIMD4<Float>(1, 1, 1, 1) : (cardIsLight ? SIMD4<Float>(1, 1, 1, 0.98) : SIMD4<Float>(0.05, 0.06, 0.09, 0.98))
            ctx.addRect(br, radiusPt: isMono ? 0 : 12, fill: bFill, clipPt: listClip, layer: .cardOverlays, bypassStyleTransform: true)
            ctx.drawText(badge, xPt: Float(br.minX + 9), yPt: Float(br.midY - 6.0), role: .monoMedium, sizePt: 10.5, color: bInk, clipPt: listClip, layer: .cardOverlays)
        }
    }

    private func measureExactBlockHeight(ctx: RenderContext, blockIndex: Int, widthPt: Float) -> Double {
        let block = blocks[blockIndex]
        let rawText = decodeBlock(blockIndex)
        switch block.kind {
        case .h1, .h2, .h3:
            let text = String(rawText.drop(while: { $0 == "#" || $0 == " " }))
            let sizePt: CGFloat = block.kind == .h1 ? 16.5 : (block.kind == .h2 ? 14.5 : 13.0)
            let lineH: Double = block.kind == .h1 ? 22.0 : (block.kind == .h2 ? 19.0 : 17.0)
            let role: FontRole = block.kind == .h1 ? .bold : .semibold
            let lines = ctx.atlas.wrapLines(text: text, role: role, sizePt: sizePt, maxWidthPt: CGFloat(widthPt), maxLines: 4)
            let topPad: Double = block.kind == .h1 ? 4.0 : 2.0
            let botPad: Double = block.kind == .h1 ? 8.0 : 4.0
            return max(20.0, topPad + Double(lines.count) * lineH + botPad)
        case .divider:
            return 14.0
        case .quote:
            let clean = String(rawText.drop(while: { $0 == ">" || $0 == " " }))
            let atoms = inlineAtoms(for: blockIndex, text: clean, sizePt: 12.0, atlas: ctx.atlas)
            let h = drawWrappedAtoms(ctx: ctx, atoms: atoms, xPt: 0, yPt: 0, maxW: max(100, widthPt - 20), sizePt: 12.0, lineH: 17.0, clipPt: .zero, isMonochrome: false, priInk: .zero, bodyInk: .zero, accentInk: .zero, chipBg: .zero, dryRun: true)
            return Double(h) + 12.0
        case .bullet:
            let atoms = inlineAtoms(for: blockIndex, text: rawText, sizePt: 12.5, atlas: ctx.atlas)
            let h = drawWrappedAtoms(ctx: ctx, atoms: atoms, xPt: 0, yPt: 0, maxW: max(100, widthPt - 10), sizePt: 12.5, lineH: 17.5, clipPt: .zero, isMonochrome: false, priInk: .zero, bodyInk: .zero, accentInk: .zero, chipBg: .zero, dryRun: true)
            return max(18.0, Double(h) + 4.0)
        case .paragraph:
            let atoms = inlineAtoms(for: blockIndex, text: rawText, sizePt: 12.5, atlas: ctx.atlas)
            let h = drawWrappedAtoms(ctx: ctx, atoms: atoms, xPt: 0, yPt: 0, maxW: widthPt, sizePt: 12.5, lineH: 18.0, clipPt: .zero, isMonochrome: false, priInk: .zero, bodyInk: .zero, accentInk: .zero, chipBg: .zero, dryRun: true)
            return max(18.0, Double(h) + 4.0)
        case .codeBlock:
            let cb = cachedWrappedCode(for: blockIndex, raw: rawText, maxLineWidthPt: max(80, widthPt - 20), atlas: ctx.atlas)
            return 22.0 + Double(max(1, cb.wrappedLines.count)) * 15.5 + 10.0
        }
    }

    private func renderBlock(
        ctx: RenderContext,
        blockIndex: Int,
        block: Block,
        rawText: String,
        xPt: Float,
        yPt: Float,
        widthPt: Float,
        clipPt: CGRect,
        isMonochrome: Bool,
        cardIsLight: Bool,
        priInk: SIMD4<Float>,
        secInk: SIMD4<Float>,
        accentInk: SIMD4<Float>,
        codeBg: SIMD4<Float>,
        codeBord: SIMD4<Float>,
        chipBg: SIMD4<Float>,
        quoteBg: SIMD4<Float>
    ) -> Float {
        switch block.kind {
        case .h1, .h2, .h3:
            let stripped = rawText.drop(while: { $0 == "#" || $0 == " " })
            let text = String(stripped)
            let sizePt: CGFloat = block.kind == .h1 ? 16.5 : (block.kind == .h2 ? 14.5 : 13.0)
            let lineH: Float = block.kind == .h1 ? 22.0 : (block.kind == .h2 ? 19.0 : 17.0)
            let role: FontRole = block.kind == .h1 ? .bold : .semibold
            let lines = ctx.atlas.wrapLines(text: text, role: role, sizePt: sizePt, maxWidthPt: CGFloat(widthPt), maxLines: 4)
            var cy = yPt + (block.kind == .h1 ? 4.0 : 2.0)
            for l in lines {
                ctx.drawText(l.text, xPt: xPt, yPt: cy, role: role, sizePt: sizePt, color: block.kind == .h1 ? priInk : (block.kind == .h2 ? priInk : accentInk), clipPt: clipPt)
                cy += lineH
            }
            if block.kind == .h1 {
                let ruleCol = isMonochrome ? SIMD4<Float>(0, 0, 0, 1) : (cardIsLight ? SIMD4<Float>(0, 0, 0, 0.14) : SIMD4<Float>(1, 1, 1, 0.14))
                ctx.addRect(CGRect(x: CGFloat(xPt), y: CGFloat(cy + 2), width: CGFloat(widthPt), height: isMonochrome ? 1.0 : 0.75), fill: ruleCol, clipPt: clipPt, bypassStyleTransform: true)
                cy += 8.0
            } else {
                cy += 4.0
            }
            return max(20.0, cy - yPt)

        case .divider:
            let ruleCol = isMonochrome ? SIMD4<Float>(0, 0, 0, 1) : (cardIsLight ? SIMD4<Float>(0, 0, 0, 0.14) : SIMD4<Float>(1, 1, 1, 0.14))
            ctx.addRect(CGRect(x: CGFloat(xPt), y: CGFloat(yPt + 6), width: CGFloat(widthPt), height: isMonochrome ? 1.25 : 0.75), fill: ruleCol, clipPt: clipPt, bypassStyleTransform: true)
            return 14.0

        case .quote:
            let clean = String(rawText.drop(while: { $0 == ">" || $0 == " " }))
            let innerW = max(100, widthPt - 20)
            let atoms = inlineAtoms(for: blockIndex, text: clean, sizePt: 12.0, atlas: ctx.atlas)
            let h = drawWrappedAtoms(ctx: ctx, atoms: atoms, xPt: xPt + 14, yPt: yPt + 6, maxW: innerW, sizePt: 12.0, lineH: 17.0, clipPt: clipPt, isMonochrome: isMonochrome, priInk: priInk, bodyInk: secInk, accentInk: accentInk, chipBg: chipBg, dryRun: true)
            let boxH = h + 12.0
            let boxR = CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(widthPt), height: CGFloat(boxH))
            ctx.addRect(boxR, radiusPt: isMonochrome ? 0 : 6, fill: quoteBg, border: isMonochrome ? SIMD4(0, 0, 0, 1) : .zero, borderWidthPt: isMonochrome ? 1.0 : 0, clipPt: clipPt, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: boxR.minX, y: boxR.minY, width: 3.5, height: boxR.height), radiusPt: isMonochrome ? 0 : 1.75, fill: accentInk, clipPt: clipPt, bypassStyleTransform: true)
            _ = drawWrappedAtoms(ctx: ctx, atoms: atoms, xPt: xPt + 14, yPt: yPt + 6, maxW: innerW, sizePt: 12.0, lineH: 17.0, clipPt: clipPt, isMonochrome: isMonochrome, priInk: priInk, bodyInk: secInk, accentInk: accentInk, chipBg: chipBg, dryRun: false)
            return boxH

        case .bullet:
            let atoms = inlineAtoms(for: blockIndex, text: rawText, sizePt: 12.5, atlas: ctx.atlas)
            let h = drawWrappedAtoms(ctx: ctx, atoms: atoms, xPt: xPt + 8, yPt: yPt + 1, maxW: max(100, widthPt - 10), sizePt: 12.5, lineH: 17.5, clipPt: clipPt, isMonochrome: isMonochrome, priInk: priInk, bodyInk: secInk, accentInk: accentInk, chipBg: chipBg, dryRun: false)
            return max(18.0, h + 4.0)

        case .paragraph:
            let atoms = inlineAtoms(for: blockIndex, text: rawText, sizePt: 12.5, atlas: ctx.atlas)
            let h = drawWrappedAtoms(ctx: ctx, atoms: atoms, xPt: xPt, yPt: yPt + 1, maxW: widthPt, sizePt: 12.5, lineH: 18.0, clipPt: clipPt, isMonochrome: isMonochrome, priInk: priInk, bodyInk: priInk, accentInk: accentInk, chipBg: chipBg, dryRun: false)
            return max(18.0, h + 4.0)

        case .codeBlock:
            let maxLineW = max(80.0, widthPt - 20.0)
            let cb = cachedWrappedCode(for: blockIndex, raw: rawText, maxLineWidthPt: maxLineW, atlas: ctx.atlas)
            let lineH: Float = 15.5
            let headerH: Float = 22.0
            let boxH = headerH + Float(max(1, cb.wrappedLines.count)) * lineH + 10.0
            let boxR = CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(widthPt), height: CGFloat(boxH))
            ctx.addRect(boxR, radiusPt: isMonochrome ? 0 : 8, fill: codeBg, border: codeBord, borderWidthPt: isMonochrome ? 1.25 : 0.75, clipPt: clipPt, bypassStyleTransform: true)

            let langIdx = Int(block.langIndex)
            let langName = langIdx < Self.languageNames.count ? Self.languageNames[langIdx] : "Code"
            ctx.drawText(langName.uppercased(), xPt: xPt + 10, yPt: yPt + 5.5, role: .monoMedium, sizePt: 9.5, color: secInk, clipPt: boxR.intersection(clipPt))
            let headSep = isMonochrome ? SIMD4<Float>(0, 0, 0, 1) : (cardIsLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.08))
            ctx.addRect(CGRect(x: boxR.minX, y: boxR.minY + CGFloat(headerH), width: boxR.width, height: isMonochrome ? 1.0 : 0.5), fill: headSep, clipPt: clipPt, bypassStyleTransform: true)

            let codeClip = boxR.insetBy(dx: 8, dy: 2).intersection(clipPt)
            if !codeClip.isNull && !codeClip.isEmpty {
                var ly = yPt + headerH + 5.0
                for toks in cb.wrappedLines {
                    var cx = xPt + 10
                    for tok in toks {
                        let col = syntaxColor(for: tok.kind, isMonochrome: isMonochrome, isLight: cardIsLight)
                        let w = ctx.drawText(tok.text, xPt: cx, yPt: ly, role: .mono, sizePt: 10.5, color: col, clipPt: codeClip)
                        cx += w
                    }
                    ly += lineH
                }
            }
            return boxH
        }
    }

    private func syntaxColor(for kind: SyntaxTokenKind, isMonochrome: Bool, isLight: Bool) -> SIMD4<Float> {
        if isMonochrome { return SIMD4(0, 0, 0, 1) }
        if isLight {
            switch kind {
            case .keyword: return SIMD4(0.58, 0.08, 0.42, 1.0)
            case .type: return SIMD4(0.06, 0.34, 0.56, 1.0)
            case .call: return SIMD4(0.18, 0.28, 0.68, 1.0)
            case .string: return SIMD4(0.68, 0.14, 0.08, 1.0)
            case .number: return SIMD4(0.04, 0.38, 0.28, 1.0)
            case .comment: return SIMD4(0.32, 0.37, 0.42, 1.0)
            case .identifier, .punctuation: return SIMD4(0.08, 0.10, 0.14, 1.0)
            }
        } else {
            switch kind {
            case .keyword: return SIMD4(0.98, 0.50, 0.78, 1.0)
            case .type: return SIMD4(0.46, 0.84, 0.98, 1.0)
            case .call: return SIMD4(0.62, 0.76, 1.0, 1.0)
            case .string: return SIMD4(0.98, 0.64, 0.44, 1.0)
            case .number: return SIMD4(0.54, 0.92, 0.68, 1.0)
            case .comment: return SIMD4(0.56, 0.62, 0.70, 1.0)
            case .identifier, .punctuation: return SIMD4(0.90, 0.92, 0.96, 1.0)
            }
        }
    }

    private func drawWrappedAtoms(
        ctx: RenderContext,
        atoms: [InlineAtom],
        xPt: Float,
        yPt: Float,
        maxW: Float,
        sizePt: CGFloat,
        lineH: Float,
        clipPt: CGRect,
        isMonochrome: Bool,
        priInk: SIMD4<Float>,
        bodyInk: SIMD4<Float>,
        accentInk: SIMD4<Float>,
        chipBg: SIMD4<Float>,
        dryRun: Bool
    ) -> Float {
        var curX: Float = 0
        var curY: Float = yPt
        for atom in atoms {
            if atom.text == " " && curX == 0 { continue }
            if curX > 0 && curX + atom.widthPt > maxW {
                curX = 0
                curY += lineH
                if atom.text == " " { continue }
            }
            if !dryRun {
                let dx = xPt + curX
                switch atom.style {
                case .code:
                    let chipR = CGRect(x: CGFloat(dx), y: CGFloat(curY - 1), width: CGFloat(min(maxW - curX, atom.widthPt - 2.0)), height: CGFloat(lineH - 2))
                    ctx.addRect(chipR, radiusPt: isMonochrome ? 0 : 4, fill: chipBg, border: isMonochrome ? SIMD4(0, 0, 0, 1) : .zero, borderWidthPt: isMonochrome ? 0.75 : 0, clipPt: clipPt, bypassStyleTransform: true)
                    ctx.drawText(atom.text, xPt: dx + 4, yPt: curY + 1, role: .monoMedium, sizePt: max(9.5, sizePt - 1.0), color: priInk, maxWidthPt: CGFloat(max(8, maxW - curX - 8)), clipPt: clipPt)
                case .bold:
                    ctx.drawText(atom.text, xPt: dx, yPt: curY, role: .semibold, sizePt: sizePt, color: priInk, maxWidthPt: CGFloat(max(8, maxW - curX)), clipPt: clipPt)
                case .italic:
                    ctx.drawText(atom.text, xPt: dx, yPt: curY, role: .italic, sizePt: sizePt, color: bodyInk, maxWidthPt: CGFloat(max(8, maxW - curX)), clipPt: clipPt)
                case .link:
                    ctx.drawText(atom.text, xPt: dx, yPt: curY, role: .medium, sizePt: sizePt, color: accentInk, maxWidthPt: CGFloat(max(8, maxW - curX)), clipPt: clipPt)
                case .regular:
                    ctx.drawText(atom.text, xPt: dx, yPt: curY, role: .regular, sizePt: sizePt, color: bodyInk, maxWidthPt: CGFloat(max(8, maxW - curX)), clipPt: clipPt)
                }
            }
            curX += atom.widthPt
        }
        return (curY - yPt) + lineH
    }
}
