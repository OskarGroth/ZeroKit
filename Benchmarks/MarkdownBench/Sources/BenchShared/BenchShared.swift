import AppKit
import CryptoKit
import Darwin
import Foundation
import QuartzCore

public enum BenchBlockKind: UInt8, Sendable {
    case h1 = 0, h2 = 1, h3 = 2, paragraph = 3, quote = 4, bullet = 5, codeBlock = 6, divider = 7
}

public struct BenchBlock: Sendable {
    public let kind: BenchBlockKind
    public let lang: String
    public let lineCount: Int
    public let byteStart: Int
    public let byteLength: Int
}

public final class BenchMarkdownDoc {
    public let rawUTF8: Data
    public let blocks: [BenchBlock]
    public let indexMs: Double

    public init(fileURL: URL) throws {
        let t0 = CACurrentMediaTime()
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        self.rawUTF8 = data
        self.blocks = Self.indexUTF8(data)
        self.indexMs = (CACurrentMediaTime() - t0) * 1000.0
    }

    public func decodeBlock(_ index: Int) -> String {
        guard index >= 0 && index < blocks.count else { return "" }
        let b = blocks[index]
        guard b.byteLength > 0, b.byteStart + b.byteLength <= rawUTF8.count else { return "" }
        return rawUTF8.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return "" }
            return String(decoding: UnsafeBufferPointer(start: base.advanced(by: b.byteStart), count: b.byteLength), as: UTF8.self)
        }
    }

    /// Identical multi-core ARM64 NEON SIMD16<UInt8> first+last byte search kernel as ZeroKit
    /// so full-buffer search is strictly apples-to-apples across harnesses.
    public func searchASCIIICase(_ query: String) -> (matchBlocks: [Int], durationMs: Double) {
        let t0 = CACurrentMediaTime()
        let needle = Array(query.lowercased().utf8)
        let nLen = needle.count
        let bCount = blocks.count
        let total = rawUTF8.count
        guard nLen > 0, total >= nLen, bCount > 0 else { return ([], 0) }
        let firstByte = needle[0]
        let lastByte = needle[nLen - 1]
        let firstIsAlpha = firstByte >= 97 && firstByte <= 122
        let lastIsAlpha = lastByte >= 97 && lastByte <= 122
        let firstVec = SIMD16<UInt8>(repeating: firstByte)
        let lastVec = SIMD16<UInt8>(repeating: lastByte)
        let caseBitVec = SIMD16<UInt8>(repeating: 0x20)

        let workers = max(1, min(ProcessInfo.processInfo.activeProcessorCount, max(1, total / (2 * 1024 * 1024))))
        let sliceSize = (total + workers - 1) / workers
        let perWorker = UnsafeMutablePointer<[Int]>.allocate(capacity: workers)
        perWorker.initialize(repeating: [], count: workers)
        defer {
            perWorker.deinitialize(count: workers)
            perWorker.deallocate()
        }
        let blks = self.blocks
        rawUTF8.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let rawAddr = UInt(bitPattern: base)
            blks.withUnsafeBufferPointer { blkBuf in
                guard let blkBase = blkBuf.baseAddress else { return }
                let blkAddr = UInt(bitPattern: blkBase)
                DispatchQueue.concurrentPerform(iterations: workers) { w in
                    let ptr = UnsafePointer<UInt8>(bitPattern: rawAddr)!
                    let bPtr = UnsafePointer<BenchBlock>(bitPattern: blkAddr)!
                    let start = w * sliceSize
                    let rawEnd = min(total, start + sliceSize)
                    guard start < rawEnd else { return }
                    let scanLimit = min(total - nLen, rawEnd - 1)

                    var lo = 0
                    var hi = bCount - 1
                    while lo < hi {
                        let mid = (lo + hi + 1) >> 1
                        if bPtr[mid].byteStart <= start { lo = mid } else { hi = mid - 1 }
                    }
                    var curBlk = lo
                    var lastAddedBlk = -1
                    var local: [Int] = []
                    local.reserveCapacity(512)

                    @inline(__always)
                    func recordMatch(at byteOff: Int) {
                        while curBlk + 1 < bCount && bPtr[curBlk + 1].byteStart <= byteOff {
                            curBlk += 1
                        }
                        if curBlk != lastAddedBlk {
                            local.append(curBlk)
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
                    let simdLimit = scanLimit - 15
                    let lastOffset = nLen - 1
                    while i <= simdLimit {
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
                        var c0 = ptr[i]
                        if c0 >= 65 && c0 <= 90 { c0 &+= 32 }
                        if c0 == firstByte && verifyMatch(at: i) {
                            recordMatch(at: i)
                        }
                        i += 1
                    }
                    perWorker[w] = local
                }
            }
        }
        var totalHits = 0
        for w in 0..<workers { totalHits += perWorker[w].count }
        var hits: [Int] = []
        hits.reserveCapacity(totalHits)
        for w in 0..<workers {
            for b in perWorker[w] {
                if hits.last != b { hits.append(b) }
            }
        }
        return (hits, (CACurrentMediaTime() - t0) * 1000.0)
    }

    private static func indexUTF8(_ data: Data) -> [BenchBlock] {
        var out: [BenchBlock] = []
        out.reserveCapacity(max(256, data.count / 160))
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let n = raw.count
            var i = 0

            @inline(__always)
            func isBlank(_ s: Int, _ e: Int) -> Bool {
                var p = s
                while p < e {
                    let b = base[p]
                    if b != 0x20 && b != 0x09 && b != 0x0D { return false }
                    p += 1
                }
                return true
            }

            @inline(__always)
            func isNumList(_ s: Int, _ e: Int) -> Bool {
                var p = s, d = 0
                while p < e && base[p] >= 0x30 && base[p] <= 0x39 && d < 6 { p += 1; d += 1 }
                return d > 0 && p + 1 < e && base[p] == 0x2E && base[p + 1] == 0x20
            }

            @inline(__always)
            func isSpecial(_ s: Int, _ e: Int) -> Bool {
                guard s < e else { return true }
                let b = base[s]
                if b == 0x23 || b == 0x3E { return true }
                if s + 2 < e && b == 0x60 && base[s + 1] == 0x60 && base[s + 2] == 0x60 { return true }
                if s + 2 < e && b == 0x2D && base[s + 1] == 0x2D && base[s + 2] == 0x2D { return true }
                if (b == 0x2D || b == 0x2A) && s + 1 < e && base[s + 1] == 0x20 { return true }
                return isNumList(s, e)
            }

            while i < n {
                var lineEnd = i
                while lineEnd < n && base[lineEnd] != 0x0A { lineEnd += 1 }
                if isBlank(i, lineEnd) {
                    i = (lineEnd < n) ? lineEnd + 1 : n
                    continue
                }
                let lineStart = i
                if lineStart + 2 < lineEnd && base[lineStart] == 0x60 && base[lineStart + 1] == 0x60 && base[lineStart + 2] == 0x60 {
                    var tS = lineStart + 3, tE = lineEnd
                    while tE > tS && (base[tE - 1] == 0x0D || base[tE - 1] == 0x20) { tE -= 1 }
                    while tS < tE && base[tS] == 0x20 { tS += 1 }
                    let lang = tE > tS ? String(decoding: UnsafeBufferPointer(start: base.advanced(by: tS), count: tE - tS), as: UTF8.self) : "code"
                    i = (lineEnd < n) ? lineEnd + 1 : n
                    let codeStart = i
                    var codeEnd = i
                    var lines = 0
                    while i < n {
                        var ce = i
                        while ce < n && base[ce] != 0x0A { ce += 1 }
                        if i + 2 < ce && base[i] == 0x60 && base[i + 1] == 0x60 && base[i + 2] == 0x60 {
                            codeEnd = i
                            i = (ce < n) ? ce + 1 : n
                            break
                        }
                        i = (ce < n) ? ce + 1 : n
                        lines += 1
                        codeEnd = i
                    }
                    while codeEnd > codeStart && (base[codeEnd - 1] == 0x0A || base[codeEnd - 1] == 0x0D) { codeEnd -= 1 }
                    out.append(BenchBlock(kind: .codeBlock, lang: lang, lineCount: max(1, lines), byteStart: codeStart, byteLength: max(0, codeEnd - codeStart)))
                    continue
                }
                let first = base[lineStart]
                let trimmedEnd = (lineEnd > lineStart && base[lineEnd - 1] == 0x0D) ? lineEnd - 1 : lineEnd
                if first == 0x23 {
                    let kind: BenchBlockKind = (lineStart + 2 < trimmedEnd && base[lineStart + 1] == 0x23 && base[lineStart + 2] == 0x23) ? .h3
                        : ((lineStart + 1 < trimmedEnd && base[lineStart + 1] == 0x23) ? .h2 : .h1)
                    out.append(BenchBlock(kind: kind, lang: "", lineCount: 1, byteStart: lineStart, byteLength: max(0, trimmedEnd - lineStart)))
                    i = (lineEnd < n) ? lineEnd + 1 : n
                } else if first == 0x2D && lineStart + 2 < trimmedEnd && base[lineStart + 1] == 0x2D && base[lineStart + 2] == 0x2D {
                    out.append(BenchBlock(kind: .divider, lang: "", lineCount: 1, byteStart: lineStart, byteLength: max(0, trimmedEnd - lineStart)))
                    i = (lineEnd < n) ? lineEnd + 1 : n
                } else if first == 0x3E {
                    out.append(BenchBlock(kind: .quote, lang: "", lineCount: 1, byteStart: lineStart, byteLength: max(0, trimmedEnd - lineStart)))
                    i = (lineEnd < n) ? lineEnd + 1 : n
                } else if ((first == 0x2D || first == 0x2A) && lineStart + 1 < trimmedEnd && base[lineStart + 1] == 0x20) || isNumList(lineStart, trimmedEnd) {
                    out.append(BenchBlock(kind: .bullet, lang: "", lineCount: 1, byteStart: lineStart, byteLength: max(0, trimmedEnd - lineStart)))
                    i = (lineEnd < n) ? lineEnd + 1 : n
                } else {
                    var paraEnd = trimmedEnd
                    var paraLines = 1
                    i = (lineEnd < n) ? lineEnd + 1 : n
                    while i < n {
                        var ne = i
                        while ne < n && base[ne] != 0x0A { ne += 1 }
                        if isBlank(i, ne) || isSpecial(i, ne) { break }
                        paraEnd = (ne > i && base[ne - 1] == 0x0D) ? ne - 1 : ne
                        paraLines += 1
                        i = (ne < n) ? ne + 1 : n
                    }
                    out.append(BenchBlock(kind: .paragraph, lang: "", lineCount: paraLines, byteStart: lineStart, byteLength: max(0, paraEnd - lineStart)))
                }
            }
        }
        return out
    }

    /// Deterministic seeded synthetic Markdown generator (varied heights, 3..18-line code blocks, inline rich spans, zero personal data).
    public static func generateDeterministicMarkdown(targetBytes: Int) -> Data {
        let topics: [[UInt8]] = [
            Array("Write-Ahead Log Segment Compaction".utf8),
            Array("Page Cache Eviction & Clock Sweep".utf8),
            Array("B-Tree Prefix Compression Pass".utf8),
            Array("Ring Buffer Telemetry Ingestion".utf8),
            Array("Checksum Verification & Scrubbing".utf8),
            Array("Snapshot Isolation Epoch Tracking".utf8),
            Array("Concurrent UTF-8 Range Indexing".utf8),
            Array("Adaptive Batch Flusher Backpressure".utf8),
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
            Array("**Observation:** Bursty write workloads saturate sequential flush queues unless backpressure signals throttle incoming batch writers early.\n\n".utf8)
        ]
        let longDeepDives: [[UInt8]] = [
            Array("**Deep Dive:** Under sustained 120 Hz viewport drag-resize and violent `0% -> 100%` thumb scrubs, naive document engines re-measure every paragraph linearly across all blocks, triggering multi-millisecond main-thread stalls and transient blank frames. By partitioning the raw UTF-8 byte buffer into `256`-block summary chunks with exact per-kind character and line counters, column reflow runs in `O(N/256)` time while lazy intra-chunk exact synchronization reconciles visible blocks against CoreText metrics on demand. Consult [Layout Reflow Architecture](https://spec.zerokit.dev/reflow) and [MVCP Anchoring](https://spec.zerokit.dev/mvcp) for full invariants.\n\n".utf8),
            Array("**Postmortem:** During a 6-hour continuous compaction stress run, tail latency widened from `1.8 ms` to `14.2 ms` whenever sequential archival readers shared LRU eviction queues with interactive point lookups. Isolating metadata index pages into a dedicated pinned tier and streaming UTF-8 slices directly off immutable mapped pages eliminated GC churn and brought `p99` presentation latency back inside the `8.33 ms` 120 Hz budget. Full telemetry traces are archived in [Incident #8841](https://spec.zerokit.dev/inc-8841).\n\n".utf8)
        ]
        let recs: [[UInt8]] = [
            Array("**Mitigation:** Partition segment descriptors into fixed `256`-entry summary chunks so offset recalculation scales linearly with chunk count rather than total blocks.\n\n".utf8),
            Array("**Mitigation:** Separate metadata index pages from sequential scan buffers in `pageCache`, applying clock-pro eviction with a strict working-set floor.\n\n".utf8)
        ]
        let quotes: [[UInt8]] = [
            Array("> Architecture note: visible blocks are decoded directly from byte ranges on demand without pre-building a full in-memory AST.\n\n".utf8),
            Array("> Indexing note: `256`-block chunk summaries allow `O(N/256)` offset recomputation whenever column width or scale changes.\n\n".utf8)
        ]
        let shortCodeA = Array("```typescript\n// Quick probe #".utf8)
        let shortCodeB = Array("\nconst budgetMs: number = 8.33;\nexport function withinBudget(dt: number): boolean { return dt <= budgetMs; }\n```\n\n".utf8)
        let tallTsA = Array("```typescript\n// Virtualized chunk anchor reconciler #".utf8)
        let tallTsB = Array("\ntype AnchorState = { blockIndex: number; localOffset: number; viewportHeight: number };\nexport class ChunkedLayoutController {\n    private readonly chunkSize: number = 256;\n    private measured = new Map<number, number>();\n\n    public locateBlock(scrollY: number, widthPt: number): AnchorState {\n        let lo = 0;\n        let hi = Math.max(0, this.chunkCount() - 1);\n        while (lo < hi) {\n            const mid = (lo + hi) >> 1;\n            if (this.chunkEndY(mid) <= scrollY) lo = mid + 1;\n            else hi = mid;\n        }\n        const label = `chunk_${lo}_w${Math.round(widthPt)}`;\n        return { blockIndex: lo * this.chunkSize, localOffset: scrollY - this.chunkStartY(lo), viewportHeight: ".utf8)
        let tallTsC = Array(" };\n    }\n    private chunkCount(): number { return 2950; }\n    private chunkStartY(idx: number): number { return idx * 14200; }\n    private chunkEndY(idx: number): number { return (idx + 1) * 14200; }\n}\n```\n\n".utf8)
        let swA = Array("```swift\n// Segmented range reader #".utf8)
        let swB = Array("\nlet range = visibleBlockRange(offsetY: scrollOffset, viewportH: height)\nfor idx in range {\n    let exactH = measureBlock(blocks[idx], tag: \"sec_".utf8)
        let swC = Array("\")\n    patchChunkDelta(blockIndex: idx, measuredHeight: exactH)\n}\n```\n\n".utf8)
        let pyA = Array("```python\n# Telemetry anomaly validator #".utf8)
        let pyB = Array("\ndef verify_zero_blanking(frames: list[float], budget_ms: float = 8.33) -> bool:\n    # Ensure every scrub frame rendered real text within 120Hz budget\n    over_budget = [dt for dt in frames if dt > budget_ms]\n    return len(over_budget) == 0 and len(frames) >= ".utf8)
        let pyC = Array("\n```\n\n".utf8)

        let h1P = Array("# Section ".utf8), h2P = Array("## Review #".utf8), h3P = Array("### Subsystem Note #".utf8)
        let dot = Array(" · ".utf8), nl2: [UInt8] = [0x0A, 0x0A]
        let list1 = Array("1. Verify `pageCache` eviction threshold at entry #".utf8)
        let list2 = Array("\n2. Validate `0% -> 100%` range seek latency across compacted segments.\n3. Confirm **monotonic chunk sums** remain consistent after online resize.\n\n---\n\n".utf8)

        var data = Data()
        data.reserveCapacity(targetBytes + 4096)
        var dBuf: [UInt8] = []
        dBuf.reserveCapacity(20)
        @inline(__always)
        func appendInt(_ v: Int) {
            if v == 0 { data.append(0x30); return }
            dBuf.removeAll(keepingCapacity: true)
            var x = v
            while x > 0 { dBuf.append(UInt8(48 + (x % 10))); x /= 10 }
            for b in dBuf.reversed() { data.append(b) }
        }

        var sec = 1
        var rng: UInt64 = 0x9E37_79B9_7F4A_7C15
        while data.count < targetBytes {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
            let tIdx = Int(rng % UInt64(topics.count))
            let iIdx = Int((rng >> 8) % UInt64(mediumIssues.count))
            let rIdx = Int((rng >> 16) % UInt64(recs.count))
            let qIdx = Int((rng >> 24) % UInt64(quotes.count))
            let variant = Int((rng >> 32) % 4)

            data.append(contentsOf: (sec % 5 == 1) ? h1P : ((sec % 5 == 0) ? h3P : h2P))
            appendInt(sec); data.append(contentsOf: dot); data.append(contentsOf: topics[tIdx]); data.append(contentsOf: nl2)
            switch variant {
            case 0:
                data.append(contentsOf: shortNotes[sec % shortNotes.count])
                data.append(contentsOf: shortCodeA); appendInt(sec); data.append(contentsOf: shortCodeB)
            case 1:
                data.append(contentsOf: longDeepDives[sec % longDeepDives.count])
                data.append(contentsOf: tallTsA); appendInt(sec); data.append(contentsOf: tallTsB); appendInt(600 + (sec % 480)); data.append(contentsOf: tallTsC)
                data.append(contentsOf: quotes[qIdx])
            case 2:
                data.append(contentsOf: mediumIssues[iIdx]); data.append(contentsOf: recs[rIdx])
                data.append(contentsOf: swA); appendInt(sec); data.append(contentsOf: swB); appendInt(sec); data.append(contentsOf: swC)
                data.append(contentsOf: list1); appendInt(sec * 13); data.append(contentsOf: list2)
            default:
                data.append(contentsOf: longDeepDives[(sec + 1) % longDeepDives.count])
                data.append(contentsOf: pyA); appendInt(sec); data.append(contentsOf: pyB); appendInt(24 + (sec % 60)); data.append(contentsOf: pyC)
                data.append(contentsOf: quotes[qIdx])
            }
            sec += 1
        }
        if data.count > targetBytes { data.removeSubrange(targetBytes..<data.count) }
        return data
    }

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Standardized Phase Metrics & Process Telemetry

public struct FrameStats: Codable, Sendable {
    public let frames: Int
    public let durationSec: Double
    public let fps: Double
    public let p50Ms: Double
    public let p95Ms: Double
    public let p99Ms: Double
    public let maxMs: Double
    /// Unadjusted main-thread wall-clock callback duration across all frameworks (ms).
    public let workP50Ms: Double
    public let workP95Ms: Double
    public let workMaxMs: Double
    /// Main-thread OS-kernel CPU execution time (`CLOCK_THREAD_CPUTIME_ID`) across all frameworks (ms).
    public let cpuWorkP50Ms: Double
    public let cpuWorkP95Ms: Double
    public let cpuWorkMaxMs: Double
    /// Estimated missed refresh intervals (`sum(floor(dt/vsync - 0.5))` for intervals `>= 1.5 * vsyncMs`).
    public let droppedFrames: Int
    /// Count of individual frame intervals `>= 1.5 * vsyncMs`.
    public let hitchEvents: Int

    public static func compute(
        intervalsMs: [Double],
        workMs: [Double],
        cpuWorkMs: [Double] = [],
        durationSec: Double,
        vsyncMs: Double = 16.667
    ) -> FrameStats {
        let validIntervals = intervalsMs.filter { $0.isFinite && $0 >= 0 }
        let validWork = workMs.filter { $0.isFinite && $0 >= 0 }
        let validCPU = cpuWorkMs.filter { $0.isFinite && $0 >= 0 }
        let safeDur = (durationSec.isFinite && durationSec > 0) ? durationSec : 0.001

        let sorted = validIntervals.sorted()
        let wSorted = validWork.sorted()
        let cSorted = validCPU.sorted()
        func pct(_ arr: [Double], _ p: Double) -> Double {
            guard !arr.isEmpty else { return 0 }
            return arr[min(arr.count - 1, max(0, Int((Double(arr.count - 1) * p).rounded())))]
        }

        // Count explicitly completed frame submissions (if 0 work samples succeeded, FPS must be 0, never callback count)
        let completedFrames = validWork.count
        let safeVsync = (vsyncMs.isFinite && vsyncMs >= 1.0) ? vsyncMs : 16.667
        let dropThreshold = safeVsync * 1.5 - 1e-6
        var dropped = 0
        var hitches = 0
        for dt in validIntervals where dt >= dropThreshold {
            hitches += 1
            let rawMissed = floor((dt / safeVsync) - 0.5 + 1e-9)
            let missed = (rawMissed.isFinite && rawMissed >= 1.0) ? Int(min(100_000.0, rawMissed)) : 1
            dropped = min(Int.max - missed, dropped) + missed
        }
        return FrameStats(
            frames: completedFrames,
            durationSec: safeDur,
            fps: completedFrames > 0 ? (Double(completedFrames) / safeDur) : 0,
            p50Ms: pct(sorted, 0.50),
            p95Ms: pct(sorted, 0.95),
            p99Ms: pct(sorted, 0.99),
            maxMs: sorted.last ?? 0,
            workP50Ms: pct(wSorted, 0.50),
            workP95Ms: pct(wSorted, 0.95),
            workMaxMs: wSorted.last ?? 0,
            cpuWorkP50Ms: pct(cSorted, 0.50),
            cpuWorkP95Ms: pct(cSorted, 0.95),
            cpuWorkMaxMs: cSorted.last ?? 0,
            droppedFrames: dropped,
            hitchEvents: hitches
        )
    }
}

public struct BenchRunReport: Codable, Sendable {
    public let framework: String
    public let fixturePath: String
    public let fixtureBytes: Int
    public let blockCount: Int
    public let coldOpenToFirstFrameMs: Double
    public let indexMs: Double
    public let scrubPhase: FrameStats
    public let blankFrames: Int
    public let resizePhase: FrameStats
    public let searchMatches: Int
    public let searchMs: Double
    public let nsViewCount: Int
    public let peakFootprintMiB: Double
    public let settledFootprintMiB: Double
    public let presentedP50Ms: Double?
    public let presentedP95Ms: Double?
    public let presentedP99Ms: Double?
    public let presentedDroppedFrames: Int?
    public let scrubAvgGpuMs: Double?
    public let scrubP95GpuMs: Double?
    public let avgGpuMs: Double?
    public let p95GpuMs: Double?

    public init(
        framework: String,
        fixturePath: String,
        fixtureBytes: Int,
        blockCount: Int,
        coldOpenToFirstFrameMs: Double,
        indexMs: Double,
        scrubPhase: FrameStats,
        blankFrames: Int,
        resizePhase: FrameStats,
        searchMatches: Int,
        searchMs: Double,
        nsViewCount: Int,
        peakFootprintMiB: Double,
        settledFootprintMiB: Double,
        presentedP50Ms: Double? = nil,
        presentedP95Ms: Double? = nil,
        presentedP99Ms: Double? = nil,
        presentedDroppedFrames: Int? = nil,
        scrubAvgGpuMs: Double? = nil,
        scrubP95GpuMs: Double? = nil,
        avgGpuMs: Double? = nil,
        p95GpuMs: Double? = nil
    ) {
        self.framework = framework
        self.fixturePath = fixturePath
        self.fixtureBytes = fixtureBytes
        self.blockCount = blockCount
        self.coldOpenToFirstFrameMs = coldOpenToFirstFrameMs
        self.indexMs = indexMs
        self.scrubPhase = scrubPhase
        self.blankFrames = blankFrames
        self.resizePhase = resizePhase
        self.searchMatches = searchMatches
        self.searchMs = searchMs
        self.nsViewCount = nsViewCount
        self.peakFootprintMiB = peakFootprintMiB
        self.settledFootprintMiB = settledFootprintMiB
        self.presentedP50Ms = presentedP50Ms
        self.presentedP95Ms = presentedP95Ms
        self.presentedP99Ms = presentedP99Ms
        self.presentedDroppedFrames = presentedDroppedFrames
        self.scrubAvgGpuMs = scrubAvgGpuMs
        self.scrubP95GpuMs = scrubP95GpuMs
        self.avgGpuMs = avgGpuMs
        self.p95GpuMs = p95GpuMs
    }
}

public enum BenchTelemetry {
    public static func physicalFootprintMiB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    @MainActor
    public static func countNSViews(in window: NSWindow?) -> Int {
        guard let root = window?.contentView else { return 0 }
        func visit(_ v: NSView) -> Int { 1 + v.subviews.reduce(0) { $0 + visit($1) } }
        return visit(root)
    }

    public static func parseArgs() -> (fixtureURL: URL, outputJSON: URL?) {
        let args = CommandLine.arguments
        var filePath = ""
        var outPath: String? = nil
        var i = 1
        while i < args.count {
            if args[i] == "--file", i + 1 < args.count { filePath = args[i + 1]; i += 2; continue }
            if args[i] == "--out", i + 1 < args.count { outPath = args[i + 1]; i += 2; continue }
            i += 1
        }
        guard !filePath.isEmpty else {
            fputs("Usage: <bench-bin> --file <path.md> [--out <result.json>]\n", stderr)
            exit(2)
        }
        return (URL(fileURLWithPath: filePath), outPath.map { URL(fileURLWithPath: $0) })
    }

    public struct WindowStageConfig: Sendable {
        public let frame: NSRect?
        public let resizeMinW: CGFloat
        public let resizeMaxW: CGFloat
        public let skipActivate: Bool
    }

    public static func windowStageConfig() -> WindowStageConfig {
        let env = ProcessInfo.processInfo.environment
        var frame: NSRect? = nil
        if let raw = env["BENCH_WINDOW_FRAME"] {
            let parts = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 4, parts[2] >= 320, parts[3] >= 240 {
                frame = NSRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
            }
        }
        var minW: CGFloat = 820.0
        var maxW: CGFloat = 1440.0
        if let raw = env["BENCH_RESIZE_RANGE"] {
            let parts = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, parts[0] >= 320, parts[1] > parts[0] {
                minW = CGFloat(parts[0])
                maxW = CGFloat(parts[1])
            }
        } else if let f = frame {
            // Default resize range stays comfortably inside the requested stage width if smaller than 1120
            if f.width < 820 {
                minW = max(360, floor(f.width * 0.68))
                maxW = f.width
            }
        }
        let skipActivate = (env["BENCH_SKIP_ACTIVATE"] == "1")
        return WindowStageConfig(frame: frame, resizeMinW: minW, resizeMaxW: maxW, skipActivate: skipActivate)
    }

    /// Returns the current thread's OS-kernel CPU execution time in milliseconds (`CLOCK_THREAD_CPUTIME_ID`).
    /// Sleeping on kernel waits (such as `CAMetalLayer.nextDrawable()` or AppKit display locks) accrues 0 ms,
    /// allowing identical, unadjusted CPU-work measurement across ZeroKit, AppKit, and SwiftUI.
    public static func threadCPUTimeMs() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000.0
    }

    public static func writeReport(_ report: BenchRunReport, to url: URL?) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try enc.encode(report)
            if let url {
                try data.write(to: url)
            }
            if let s = String(data: data, encoding: .utf8) {
                print(s)
            }
        } catch {
            fputs("BenchTelemetry.writeReport error: \(error)\n", stderr)
            exit(2)
        }
    }
}
