import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import ZeroKitCore
import ZeroKitMac
import simd

/// Deterministic 120 Hz Streaming Agent Transcript inside the Lists tab.
///
/// Proves live-mutation GPU UI invariants that static file viewers never exercise:
/// - **200 / 400 / 800 tok/s incremental tail streaming** into Markdown + fenced Swift/MSL code blocks.
/// - **Out-of-order parallel tool-call completions & expansions above the viewport** with exact
///   `0.0 pt` scroll-anchor preservation when reading earlier messages.
/// - **Interactive live unified code diff hunk** with Accept / Reject controls mid-stream.
/// - **Stable text selection (`⌘C`)** while tokens stream below and tool cards mutate above.
@MainActor
public final class StreamingTranscriptLab {
    public enum ToolStatus: String, Sendable {
        case running
        case done
    }

    public enum DiffDecision: String, Sendable {
        case pending
        case accepted
        case rejected
    }

    public enum EntryKind: Sendable {
        case userPrompt(text: String)
        case toolCall(name: String, detail: String, outputLines: [String], completeAtSec: Double)
        case assistantMarkdown(fullText: String, startAtSec: Double)
        case codeDiff(file: String, lines: [String], revealAtSec: Double)
    }

    public struct Entry: Sendable {
        public let id: String
        public let kind: EntryKind
        public var toolStatus: ToolStatus = .running
        public var isExpanded: Bool = false
        public var revealedChars: Int = 0
        public var diffDecision: DiffDecision = .pending
        public var measuredHeight: Float = 0
    }

    public var entries: [Entry] = []
    public var scroll = ScrollAxisState()
    public var isPlaying: Bool = true
    public var isAutoFollow: Bool = true
    public var speedMultiplier: Float = 1.0 // 1x = 200 tok/s, 2x = 400 tok/s, 4x = 800 tok/s
    public private(set) var elapsedSec: Double = 0.0
    public private(set) var totalStreamedTokens: Int = 0
    public private(set) var liveTokensPerSec: Double = 200.0
    public private(set) var maxAnchorDriftPt: Float = 0.0
    public private(set) var lastAnchorAdjustCount: Int = 0

    public let textSelection = NativeTextSelection()
    private var isSelectingText: Bool = false
    private var lastAtlas: GlyphAtlas?
    private var lastViewportClip: CGRect = .zero
    private var lastLayoutWidth: Float = -1
    private var entryTopY: [Float] = []
    private var totalContentH: Float = 0
    private var anchoredEntryID: String?
    private var anchoredEntryOffsetInViewport: Float = 0

    public init() {
        reset()
    }

    public func reset() {
        elapsedSec = 0.0
        totalStreamedTokens = 0
        maxAnchorDriftPt = 0.0
        lastAnchorAdjustCount = 0
        isPlaying = true
        isAutoFollow = true
        textSelection.clear()
        anchoredEntryID = nil
        lastLayoutWidth = -1

        entries = [
            Entry(
                id: "stream_user_1",
                kind: .userPrompt(
                    text: "Audit ZeroKit's Metal compositor for idle memory leaks and live-resize drawable stalls, then patch the two worst offenders with regression tests."
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_tool_read_comp",
                kind: .toolCall(
                    name: "read_file",
                    detail: "Sources/ZeroKitCore/Compositor/Compositor.swift",
                    outputLines: [
                        "L142: sceneTex & glassMipTex allocated in 256px buckets (.rgba16Float)",
                        "L289: enterIdleMemoryReclaim() marks offscreen targets MTLPurgeableState.volatile",
                        "L412: 6-mip Gaussian pyramid rendered full-mip (zero scissor NaN contamination)"
                    ],
                    completeAtSec: 1.4
                ),
                toolStatus: .running,
                isExpanded: false
            ),
            Entry(
                id: "stream_tool_profile_agx",
                kind: .toolCall(
                    name: "profile_metal",
                    detail: "vmmap + Metal GPU counter trace (2560×1600 @ 120 Hz)",
                    outputLines: [
                        "Idle caret blink @ 0.56s kept 193.4 MiB AGX driver heap pinned indefinitely",
                        "Live drag-resize with maximumDrawableCount=2 stalled nextDrawable() up to 420 ms",
                        "Switching 2 <-> 3 drawables during live resize dropped p95 resize work to 3.07 ms"
                    ],
                    completeAtSec: 2.3
                ),
                toolStatus: .running,
                isExpanded: false
            ),
            Entry(
                id: "stream_tool_tests",
                kind: .toolCall(
                    name: "swift_test",
                    detail: "swift test --filter ZeroKitTests (43 GPU/AX/IME invariants)",
                    outputLines: [
                        "Test Case 'test256pxBucketedTargetsZeroReallocDuringRapidResize' passed (0.052s)",
                        "Test Case 'testAppleLiquidGlassCalibrationAndPixelParity' passed (0.010s)",
                        "Executed 43 tests, with 0 failures in 5.28s"
                    ],
                    completeAtSec: 3.2
                ),
                toolStatus: .running,
                isExpanded: false
            ),
            Entry(
                id: "stream_asst_1",
                kind: .assistantMarkdown(
                    fullText: """
Found both root causes from the live AGX trace and compositor audit:

1. **193 MiB AGX Idle Heap Trap:** When a text field stays focused, the 0.56 s caret blink timer submits tiny Metal passes indefinitely, preventing Apple's GPU driver from releasing its resident heap. Settling the caret solid-visible after 10.6 s drops Metal wakes to true 0 Hz and releases the App Nap latency exemption 1.5 s later.
2. **Live-Resize `nextDrawable()` Stalls:** Holding `maximumDrawableCount = 2` saves an extra 4K IOSurface at rest, but during `presentsWithTransaction = true` live resize the WindowServer holds drawable #1 while the active `CATransaction` holds drawable #2. Latching `maximumDrawableCount = 3` strictly inside `viewWillStartLiveResize()` eliminates the stall while keeping idle VRAM lean.

```swift
func pauseDisplayLinkForIdle() {
    displayLink?.isPaused = true
    isIdleSuspended = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
        guard let self, self.isIdleSuspended else { return }
        self.endAppNapOptOut()
        self.compositor.enterIdleMemoryReclaim()
    }
}
```
""",
                    startAtSec: 0.25
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_diff_1",
                kind: .codeDiff(
                    file: "Sources/ZeroKitMac/ZeroKitCanvasView.swift",
                    lines: [
                        "@@ -578,6 +578,7 @@ public func requestRender(immediateWake: Bool = false) {",
                        "     isDirty = true",
                        "     isIdleSuspended = false",
                        "     lastActivityTime = CACurrentMediaTime()",
                        "+    beginAppNapOptOutIfNeeded()",
                        "     setupDisplayLinkIfNeeded()",
                        "@@ -765,5 +766,6 @@ private func pauseDisplayLinkForIdle() {",
                        "     let item = DispatchWorkItem { [weak self] in",
                        "         guard let self, self.isIdleSuspended else { return }",
                        "-        self.compositor.enterIdleMemoryReclaim()",
                        "+        self.endAppNapOptOut()",
                        "+        self.compositor.enterIdleMemoryReclaim()",
                        "     }"
                    ],
                    revealAtSec: 2.1
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_asst_2",
                kind: .assistantMarkdown(
                    fullText: """
All 43 automated GPU, accessibility, IME, and pixel-parity tests pass after applying the patch.

- **Idle footprint:** `0 Hz` display link, `0` active App Nap tokens, offscreen targets & glyph atlas pages marked `MTLPurgeableState.volatile`.
- **120 Hz live resize:** `0` intra-bucket Metal texture allocations and `3.07 ms` p95 frame work across 497k Markdown blocks.
- **Scroll anchoring:** Try scrolling up to inspect `read_file` or clicking **Expand Tool Above** while this stream runs — your viewport stays pinned to the exact pixel (`0.0 pt` drift) and active text selections remain intact.
""",
                    startAtSec: 2.8
                ),
                isExpanded: true
            )
        ]

        // Seed initial state cleanly at t=0.45s so opening the Stream tab shows live active streaming immediately!
        advanceStream(dt: 0.45)
    }

    public func setSpeed(_ mult: Float) {
        speedMultiplier = max(1.0, min(4.0, mult))
        liveTokensPerSec = Double(200.0 * speedMultiplier)
    }

    /// Deterministically triggers an out-of-order tool-card expansion above the anchored message
    /// (useful both for interactive user demoing and automated `--agent-inspect` / XCTest anchor-drift verification).
    @discardableResult
    public func triggerAboveViewportExpansion() -> Bool {
        captureScrollAnchor()
        let anchorIdx = anchoredEntryID.flatMap { aid in entries.firstIndex(where: { $0.id == aid }) } ?? entries.count
        for i in 0..<min(anchorIdx, entries.count) {
            if case .toolCall = entries[i].kind {
                entries[i].toolStatus = .done
                if !entries[i].isExpanded {
                    entries[i].isExpanded = true
                    if lastLayoutWidth > 60 {
                        recomputeLayoutAndPreserveAnchor(widthPt: lastLayoutWidth, atlas: lastAtlas)
                    }
                    return true
                }
            }
        }
        // If all tool cards above anchor are already expanded, toggle the first one above anchor to verify shrink/grow anchor stability
        for i in 0..<min(anchorIdx, entries.count) {
            if case .toolCall = entries[i].kind {
                entries[i].isExpanded.toggle()
                if lastLayoutWidth > 60 {
                    recomputeLayoutAndPreserveAnchor(widthPt: lastLayoutWidth, atlas: lastAtlas)
                }
                return true
            }
        }
        return false
    }

    public func step(dt: Float) -> Bool {
        var active = false
        if scroll.step(dt: dt) {
            active = true
        }
        if isPlaying {
            let stillStreaming = advanceStream(dt: Double(dt))
            if stillStreaming {
                active = true
            }
        }
        return active
    }

    @discardableResult
    public func advanceStream(dt: Double) -> Bool {
        let scaledDt = max(0, min(0.25, dt)) * Double(speedMultiplier)
        elapsedSec += scaledDt
        liveTokensPerSec = Double(200.0 * speedMultiplier)

        var mutated = false
        var anyIncomplete = false
        let charsPerSec = 820.0 // ~205 tokens/sec at 4 chars/token (1x), up to 820 tok/s at 4x!

        captureScrollAnchor()

        for i in entries.indices {
            switch entries[i].kind {
            case .userPrompt:
                break
            case .toolCall(_, _, _, let completeAt):
                if entries[i].toolStatus == .running {
                    if elapsedSec >= completeAt {
                        entries[i].toolStatus = .done
                        entries[i].isExpanded = true
                        mutated = true
                    } else {
                        anyIncomplete = true
                    }
                }
            case .assistantMarkdown(let fullText, let startAt):
                let total = fullText.count
                if elapsedSec >= startAt {
                    let target = min(total, Int((elapsedSec - startAt) * charsPerSec))
                    if target > entries[i].revealedChars {
                        entries[i].revealedChars = target
                        mutated = true
                    }
                }
                if entries[i].revealedChars < total {
                    anyIncomplete = true
                }
            case .codeDiff(_, let lines, let revealAt):
                let total = lines.count
                if elapsedSec >= revealAt {
                    let target = min(total, max(1, Int((elapsedSec - revealAt) * 14.0)))
                    if target > entries[i].revealedChars {
                        entries[i].revealedChars = target
                        mutated = true
                    }
                }
                if entries[i].revealedChars < total {
                    anyIncomplete = true
                }
            }
        }

        // Recompute streamed token count
        var chars = 0
        for e in entries {
            switch e.kind {
            case .assistantMarkdown: chars += e.revealedChars
            case .codeDiff(_, let lines, _):
                for l in lines.prefix(e.revealedChars) { chars += l.count }
            case .toolCall(_, _, let out, _):
                if e.toolStatus == .done {
                    for l in out { chars += l.count }
                }
            case .userPrompt: break
            }
        }
        totalStreamedTokens = chars / 4

        if mutated && lastLayoutWidth > 60 {
            recomputeLayoutAndPreserveAnchor(widthPt: lastLayoutWidth, atlas: lastAtlas)
        }
        if !anyIncomplete {
            isPlaying = false
        }
        return anyIncomplete || mutated
    }

    public func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool) {
        if deltaY < -0.5 {
            // User scrolled UP (decreasing offset) to read earlier messages -> disengage tail auto-follow!
            isAutoFollow = false
        }
        scroll.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
        if scroll.offset >= max(0, scroll.maxOffset - 6) && deltaY > 0.5 {
            isAutoFollow = true
        }
        captureScrollAnchor()
    }

    public func handleAction(id: String) -> Bool {
        if id == "stream_toggle_play" {
            if !isPlaying && isStreamComplete() {
                reset()
            } else {
                isPlaying.toggle()
            }
            return true
        }
        if id == "stream_restart" {
            reset()
            return true
        }
        if id == "stream_speed_1x" { setSpeed(1.0); return true }
        if id == "stream_speed_2x" { setSpeed(2.0); return true }
        if id == "stream_speed_4x" { setSpeed(4.0); return true }
        if id == "stream_trigger_above_expand" {
            _ = triggerAboveViewportExpansion()
            return true
        }
        if id == "stream_jump_live" {
            isAutoFollow = true
            scroll.snapTo(scroll.maxOffset)
            return true
        }
        if id == "stream_diff_accept" {
            for i in entries.indices where entries[i].id == "stream_diff_1" {
                entries[i].diffDecision = .accepted
                return true
            }
        }
        if id == "stream_diff_reject" {
            for i in entries.indices where entries[i].id == "stream_diff_1" {
                entries[i].diffDecision = .rejected
                return true
            }
        }
        if id.hasPrefix("stream_tool_toggle_") {
            let targetID = String(id.dropFirst("stream_tool_toggle_".count))
            for i in entries.indices where entries[i].id == targetID {
                captureScrollAnchor()
                entries[i].isExpanded.toggle()
                if lastLayoutWidth > 60 {
                    recomputeLayoutAndPreserveAnchor(widthPt: lastLayoutWidth, atlas: lastAtlas)
                }
                return true
            }
        }
        return false
    }

    public func handlePointerDown(pointPt: CGPoint, clickCount: Int = 1) -> Bool {
        guard lastViewportClip.contains(pointPt), let atlas = lastAtlas else {
            textSelection.clear()
            return false
        }
        if clickCount >= 2, textSelection.selectWord(at: pointPt, atlas: atlas) != nil {
            isSelectingText = false
            return true
        }
        if textSelection.beginDrag(at: pointPt, atlas: atlas) {
            isSelectingText = true
            return true
        }
        textSelection.clear()
        return false
    }

    public func handlePointerDrag(pointPt: CGPoint) {
        if isSelectingText, let atlas = lastAtlas {
            textSelection.updateDrag(at: pointPt, atlas: atlas)
        }
    }

    public func handlePointerUp() {
        if isSelectingText {
            isSelectingText = false
            textSelection.endDrag()
        }
    }

    public func selectedText() -> String {
        guard textSelection.hasSelection else { return "" }
        return textSelection.selectedText { [weak self] idx in
            self?.plainText(for: idx) ?? ""
        }
    }

    public func plainText(for entryIndex: Int) -> String {
        guard entryIndex >= 0 && entryIndex < entries.count else { return "" }
        let e = entries[entryIndex]
        switch e.kind {
        case .userPrompt(let t): return t
        case .toolCall(let name, let detail, let lines, _):
            return "\(name) \(detail)\n" + lines.joined(separator: "\n")
        case .assistantMarkdown(let full, _):
            return String(full.prefix(e.revealedChars))
        case .codeDiff(let file, let lines, _):
            return "\(file)\n" + lines.prefix(e.revealedChars).joined(separator: "\n")
        }
    }

    private func isStreamComplete() -> Bool {
        for e in entries {
            switch e.kind {
            case .toolCall: if e.toolStatus == .running { return false }
            case .assistantMarkdown(let full, _): if e.revealedChars < full.count { return false }
            case .codeDiff(_, let lines, _): if e.revealedChars < lines.count { return false }
            case .userPrompt: break
            }
        }
        return true
    }

    // MARK: - Deterministic Layout & Zero-Drift Scroll Anchor Math

    public func captureScrollAnchor() {
        guard !entries.isEmpty, entryTopY.count == entries.count else { return }
        let curScroll = scroll.offset
        let vpH = max(200, Float(lastViewportClip.height))
        // Prefer anchoring the first visible prose/diff message inside the viewport so expanding
        // tool cards above the reader's gaze never shifts the text they are actively reading!
        for i in entries.indices {
            let top = entryTopY[i]
            let bot = top + entries[i].measuredHeight
            guard bot > curScroll + 2 && top < curScroll + vpH - 12 else { continue }
            switch entries[i].kind {
            case .assistantMarkdown, .codeDiff:
                if entries[i].measuredHeight > 1 {
                    anchoredEntryID = entries[i].id
                    anchoredEntryOffsetInViewport = top - curScroll
                    return
                }
            case .userPrompt, .toolCall:
                break
            }
        }
        // Fallback: first visible entry of any kind
        for i in entries.indices {
            let top = entryTopY[i]
            let bot = top + entries[i].measuredHeight
            if bot > curScroll + 2 {
                anchoredEntryID = entries[i].id
                anchoredEntryOffsetInViewport = top - curScroll
                return
            }
        }
    }

    public func anchorScreenY(for entryID: String) -> Float? {
        guard let idx = entries.firstIndex(where: { $0.id == entryID }), idx < entryTopY.count else { return nil }
        return entryTopY[idx] - scroll.offset
    }

    public func recomputeLayoutAndPreserveAnchor(widthPt: Float, atlas: GlyphAtlas?) {
        let oldAnchorID = anchoredEntryID
        let oldAnchorRelY = anchoredEntryOffsetInViewport
        let wasFollowing = isAutoFollow

        let contentW = max(240, widthPt - 36)
        let padTop: Float = 14
        let gap: Float = 12
        var curY: Float = padTop
        entryTopY = Array(repeating: 0, count: entries.count)

        for i in entries.indices {
            entryTopY[i] = curY
            let h = measureEntryHeight(entries[i], widthPt: contentW, atlas: atlas)
            entries[i].measuredHeight = h
            curY += h + gap
        }
        totalContentH = curY + 56
        lastLayoutWidth = widthPt

        let vpH = max(200, Float(lastViewportClip.height))
        scroll.updateExtents(content: totalContentH, viewport: vpH)

        if wasFollowing {
            scroll.snapTo(scroll.maxOffset)
        } else if let aid = oldAnchorID, let idx = entries.firstIndex(where: { $0.id == aid }) {
            let desiredOffset = max(0, min(scroll.maxOffset, entryTopY[idx] - oldAnchorRelY))
            if abs(desiredOffset - scroll.offset) > 0.01 {
                scroll.snapTo(desiredOffset)
                lastAnchorAdjustCount += 1
            }
            let actualRelY = entryTopY[idx] - scroll.offset
            let drift = abs(actualRelY - oldAnchorRelY)
            // Only track drift when the anchor isn't clamped by offset == 0 or maxOffset
            if desiredOffset > 0.1 && desiredOffset < scroll.maxOffset - 0.1 {
                maxAnchorDriftPt = max(maxAnchorDriftPt, drift)
            }
        }
    }

    private func measureEntryHeight(_ e: Entry, widthPt: Float, atlas: GlyphAtlas?) -> Float {
        switch e.kind {
        case .userPrompt(let text):
            let lines = wrapLines(text, widthPt: widthPt - 32, role: .medium, sizePt: 13.0, atlas: atlas)
            return 34 + Float(max(1, lines.count)) * 19.5 + 14
        case .toolCall(_, _, let outLines, _):
            let base: Float = 44
            if !e.isExpanded { return base }
            return base + 10 + Float(max(1, outLines.count)) * 17.0 + 10
        case .assistantMarkdown(let full, _):
            let vis = String(full.prefix(e.revealedChars))
            if vis.isEmpty { return 0 }
            let blocks = splitMarkdownSegments(vis)
            var h: Float = 26
            for b in blocks {
                if b.isCode {
                    let cLines = max(1, b.text.split(separator: "\n", omittingEmptySubsequences: false).count)
                    h += 28 + Float(cLines) * 16.5 + 14
                } else {
                    let lines = wrapLines(b.text, widthPt: widthPt - 28, role: .regular, sizePt: 13.0, atlas: atlas)
                    h += Float(max(1, lines.count)) * 19.5 + 8
                }
            }
            return h + 8
        case .codeDiff(_, _, _):
            if e.revealedChars == 0 { return 0 }
            return 38 + Float(e.revealedChars) * 17.0 + 14
        }
    }

    private struct StreamSegment {
        let isCode: Bool
        let text: String
    }

    private func splitMarkdownSegments(_ s: String) -> [StreamSegment] {
        var out: [StreamSegment] = []
        let parts = s.components(separatedBy: "```")
        for (idx, raw) in parts.enumerated() {
            var cleaned = raw
            if idx % 2 == 1 {
                // Strip optional language header line like "swift\n"
                if let nl = cleaned.firstIndex(of: "\n") {
                    cleaned = String(cleaned[cleaned.index(after: nl)...])
                }
            }
            let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                out.append(StreamSegment(isCode: idx % 2 == 1, text: trimmed))
            }
        }
        return out
    }

    private func wrapLines(_ text: String, widthPt: Float, role: FontRole, sizePt: CGFloat, atlas: GlyphAtlas?) -> [String] {
        let maxW = max(120, CGFloat(widthPt))
        if let atlas {
            return atlas.wrapLines(text: text, role: role, sizePt: sizePt, maxWidthPt: maxW).map(\.text)
        }
        let approxChars = max(24, Int(widthPt / 7.2))
        var result: [String] = []
        for para in text.components(separatedBy: "\n") {
            if para.isEmpty { result.append(""); continue }
            var cur = ""
            for word in para.split(separator: " ") {
                if cur.isEmpty { cur = String(word) }
                else if cur.count + 1 + word.count <= approxChars { cur += " " + word }
                else { result.append(cur); cur = String(word) }
            }
            if !cur.isEmpty { result.append(cur) }
        }
        return result
    }

    // MARK: - GPU Scene Builder

    public func buildScene(ctx: RenderContext, area: CGRect, hoveredID: String?) {
        lastAtlas = ctx.atlas
        textSelection.beginFrame()

        // 1. Compact live-stream HUD & control bar (34pt)
        let hudR = CGRect(x: area.minX, y: area.minY, width: area.width, height: 34)
        let hudFill = ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.035) : SIMD4<Float>(1, 1, 1, 0.04)
        ctx.addRect(hudR, radiusPt: 8, fill: hudFill, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: area, layer: .glassChrome)

        var bx = hudR.minX + 8
        let btnY = hudR.minY + 5
        let btnH: CGFloat = 24
        ctx.button(
            id: "stream_toggle_play",
            rect: CGRect(x: bx, y: btnY, width: 72, height: btnH),
            label: isPlaying ? "Pause" : "Stream",
            symbol: isPlaying ? "pause.fill" : "play.fill",
            style: .accent,
            isSelected: isPlaying,
            isHovered: hoveredID == "stream_toggle_play",
            fontSizePt: 11,
            radiusPt: 6,
            layer: .glassChrome,
            zOrder: 60
        )
        bx += 78

        ctx.button(
            id: "stream_restart",
            rect: CGRect(x: bx, y: btnY, width: 78, height: btnH),
            label: "Replay",
            symbol: "arrow.counterclockwise",
            style: .subtle,
            isHovered: hoveredID == "stream_restart",
            fontSizePt: 11,
            radiusPt: 6,
            layer: .glassChrome,
            zOrder: 60
        )
        bx += 84

        let speeds: [(Float, String, String)] = [
            (1.0, "stream_speed_1x", "200 t/s"),
            (2.0, "stream_speed_2x", "400 t/s"),
            (4.0, "stream_speed_4x", "800 t/s")
        ]
        for (mult, sid, lbl) in speeds {
            let sel = abs(speedMultiplier - mult) < 0.1
            ctx.button(
                id: sid,
                rect: CGRect(x: bx, y: btnY, width: 58, height: btnH),
                label: lbl,
                style: sel ? .accent : .subtle,
                isSelected: sel,
                isHovered: hoveredID == sid,
                fontSizePt: 10.5,
                radiusPt: 6,
                layer: .glassChrome,
                zOrder: 60
            )
            bx += 62
        }

        if area.width > 720 {
            ctx.button(
                id: "stream_trigger_above_expand",
                rect: CGRect(x: bx + 4, y: btnY, width: 158, height: btnH),
                label: "Expand Tool Above",
                symbol: "arrow.up.and.down.text.horizontal",
                style: .subtle,
                isHovered: hoveredID == "stream_trigger_above_expand",
                fontSizePt: 10.5,
                radiusPt: 6,
                layer: .glassChrome,
                zOrder: 60
            )
        }

        // Right-aligned live stream telemetry
        let activeTools = entries.filter {
            if case .toolCall = $0.kind { return $0.toolStatus == .running }
            return false
        }.count
        let statsStr = String(
            format: "%d tok · %d running · Drift %.1f pt",
            totalStreamedTokens,
            activeTools,
            maxAnchorDriftPt
        )
        let stW = Float(ctx.atlas.measureWidth(text: statsStr, role: .mono, sizePt: 10.5))
        ctx.drawText(
            statsStr,
            xPt: Float(hudR.maxX) - stW - 10,
            yPt: Float(hudR.midY - 6.0),
            role: .mono,
            sizePt: 10.5,
            color: maxAnchorDriftPt < 0.5 ? ctx.palette.good : ctx.palette.warn,
            clipPt: hudR,
            layer: .glassChrome
        )

        // 2. Scrollable Transcript Viewport
        let vp = CGRect(x: area.minX, y: hudR.maxY + 8, width: area.width, height: max(120, area.maxY - hudR.maxY - 12))
        lastViewportClip = vp
        let colW = Float(min(860.0, vp.width - 12))
        let colX = vp.minX + floor((vp.width - CGFloat(colW)) * 0.5)

        if abs(lastLayoutWidth - colW) > 0.5 || entryTopY.count != entries.count {
            recomputeLayoutAndPreserveAnchor(widthPt: colW, atlas: ctx.atlas)
        }

        ctx.registerHit(HitRegion(
            id: "stream_transcript_scroll",
            rectPt: vp,
            clipRectPt: vp,
            zOrder: 5,
            role: .scrollArea,
            label: "Streaming Agent Transcript",
            isInteractive: false
        ))

        let scrollOff = scroll.offset
        let cardSurface = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 0.94) : SIMD4<Float>(0.13, 0.135, 0.15, 0.96)
        let codeBg = ctx.palette.isLight ? SIMD4<Float>(0.94, 0.95, 0.97, 1) : SIMD4<Float>(0.08, 0.085, 0.10, 1)

        for i in entries.indices {
            let e = entries[i]
            guard e.measuredHeight > 1 else { continue }
            let screenY = vp.minY + CGFloat(entryTopY[i] - scrollOff)
            let cardR = CGRect(x: colX, y: screenY, width: CGFloat(colW), height: CGFloat(e.measuredHeight))
            if cardR.maxY < vp.minY - 24 || cardR.minY > vp.maxY + 24 { continue }

            let cardClip = cardR.intersection(vp)
            switch e.kind {
            case .userPrompt(let text):
                let userBg = ctx.palette.isLight ? SIMD4<Float>(0.0, 0.44, 0.95, 0.09) : SIMD4<Float>(0.10, 0.48, 0.98, 0.14)
                let userBord = ctx.palette.isLight ? SIMD4<Float>(0.0, 0.44, 0.95, 0.24) : SIMD4<Float>(0.24, 0.62, 1.0, 0.28)
                ctx.addRect(cardR, radiusPt: 10, fill: userBg, border: userBord, borderWidthPt: 0.75, clipPt: vp, layer: .baseChrome)
                ctx.drawText("USER PROMPT", xPt: Float(cardR.minX + 14), yPt: Float(cardR.minY + 10), role: .semibold, sizePt: 9.5, color: ctx.palette.accent, clipPt: cardClip, layer: .baseChrome)
                let lines = wrapLines(text, widthPt: colW - 32, role: .medium, sizePt: 13.0, atlas: ctx.atlas)
                var ly = cardR.minY + 28
                for (li, line) in lines.enumerated() {
                    textSelection.register(SelectableLine(blockID: e.id, blockIndex: i, lineOrdinal: li, text: line, rectPt: CGRect(x: cardR.minX + 14, y: ly, width: cardR.width - 28, height: 19.5), role: .medium, sizePt: 13.0))
                    ctx.drawText(line, xPt: Float(cardR.minX + 14), yPt: Float(ly), role: .medium, sizePt: 13.0, color: ctx.palette.textPrimary, clipPt: cardClip, layer: .baseChrome)
                    ly += 19.5
                }
                ctx.registerHit(HitRegion(id: e.id, rectPt: cardR, clipRectPt: vp, zOrder: 12, role: .row, label: "User prompt", value: text, groupID: "stream_transcript_scroll", isInteractive: false))

            case .toolCall(let name, let detail, let outLines, _):
                let isDone = (e.toolStatus == .done)
                let dotCol = isDone ? ctx.palette.good : ctx.palette.warn
                ctx.addRect(cardR, radiusPt: 9, fill: cardSurface, border: ctx.palette.border, borderWidthPt: 0.65, clipPt: vp, layer: .baseChrome)
                let headerR = CGRect(x: cardR.minX, y: cardR.minY, width: cardR.width, height: 42)
                ctx.addRect(CGRect(x: headerR.minX + 14, y: headerR.midY - 3.5, width: 7, height: 7), radiusPt: 3.5, fill: dotCol, clipPt: cardClip, layer: .baseChrome)
                ctx.drawText(name, xPt: Float(headerR.minX + 28), yPt: Float(headerR.midY - 7.5), role: .monoMedium, sizePt: 12.0, color: ctx.palette.textPrimary, clipPt: cardClip, layer: .baseChrome)
                let nameW = Float(ctx.atlas.measureWidth(text: name, role: .monoMedium, sizePt: 12.0))
                ctx.drawText(detail, xPt: Float(headerR.minX + 38) + nameW, yPt: Float(headerR.midY - 7.0), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, maxWidthPt: max(40, headerR.width - CGFloat(nameW) - 130), clipPt: cardClip, layer: .baseChrome)
                let badgeStr = isDone ? (e.isExpanded ? "Done ▾" : "Done ▸") : "Running…"
                let bw = Float(ctx.atlas.measureWidth(text: badgeStr, role: .medium, sizePt: 10.5))
                ctx.drawText(badgeStr, xPt: Float(headerR.maxX) - bw - 14, yPt: Float(headerR.midY - 6.5), role: .medium, sizePt: 10.5, color: dotCol, clipPt: cardClip, layer: .baseChrome)
                ctx.registerHit(HitRegion(id: "stream_tool_toggle_\(e.id)", rectPt: headerR, clipRectPt: vp, zOrder: 18, role: .button, label: "Tool \(name) \(isDone ? "done" : "running")", value: e.isExpanded ? "expanded" : "collapsed", groupID: "stream_transcript_scroll"))

                if e.isExpanded {
                    let bodyR = CGRect(x: cardR.minX + 10, y: headerR.maxY + 2, width: cardR.width - 20, height: cardR.height - 50)
                    ctx.addRect(bodyR, radiusPt: 6, fill: codeBg, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: cardClip, layer: .baseChrome)
                    var oy = bodyR.minY + 6
                    for ol in outLines {
                        ctx.drawText(ol, xPt: Float(bodyR.minX + 10), yPt: Float(oy), role: .mono, sizePt: 11.0, color: ctx.palette.textSecondary, maxWidthPt: bodyR.width - 20, clipPt: cardClip, layer: .baseChrome)
                        oy += 17.0
                    }
                }

            case .assistantMarkdown(let full, _):
                let vis = String(full.prefix(e.revealedChars))
                let isStreamingHere = e.revealedChars < full.count && isPlaying
                ctx.addRect(cardR, radiusPt: 10, fill: cardSurface, border: ctx.palette.border, borderWidthPt: 0.6, clipPt: vp, layer: .baseChrome)
                ctx.drawText(isStreamingHere ? "AGENT · STREAMING" : "AGENT", xPt: Float(cardR.minX + 14), yPt: Float(cardR.minY + 9), role: .semibold, sizePt: 9.5, color: isStreamingHere ? ctx.palette.accent : ctx.palette.textMuted, clipPt: cardClip, layer: .baseChrome)

                var ly = cardR.minY + 26
                var lineOrd = 0
                let segs = splitMarkdownSegments(vis)
                for seg in segs {
                    if seg.isCode {
                        let cLines = seg.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                        let boxH = CGFloat(20.0 + Double(max(1, cLines.count)) * 16.5)
                        let cRect = CGRect(x: cardR.minX + 12, y: ly, width: cardR.width - 24, height: boxH)
                        ctx.addRect(cRect, radiusPt: 7, fill: codeBg, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: cardClip, layer: .baseChrome)
                        var cy = cRect.minY + 8
                        for cl in cLines {
                            textSelection.register(SelectableLine(blockID: e.id, blockIndex: i, lineOrdinal: lineOrd, text: cl, rectPt: CGRect(x: cRect.minX + 10, y: cy, width: cRect.width - 20, height: 16.5), role: .mono, sizePt: 11.5))
                            ctx.drawText(cl, xPt: Float(cRect.minX + 10), yPt: Float(cy), role: .mono, sizePt: 11.5, color: ctx.palette.textPrimary, maxWidthPt: cRect.width - 20, clipPt: cardClip, layer: .baseChrome)
                            lineOrd += 1
                            cy += 16.5
                        }
                        ly = cRect.maxY + 10
                    } else {
                        let cleanProse = seg.text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
                        let lines = wrapLines(cleanProse, widthPt: colW - 28, role: .regular, sizePt: 13.0, atlas: ctx.atlas)
                        for line in lines {
                            textSelection.register(SelectableLine(blockID: e.id, blockIndex: i, lineOrdinal: lineOrd, text: line, rectPt: CGRect(x: cardR.minX + 14, y: ly, width: cardR.width - 28, height: 19.5), role: .regular, sizePt: 13.0))
                            ctx.drawText(line, xPt: Float(cardR.minX + 14), yPt: Float(ly), role: .regular, sizePt: 13.0, color: ctx.palette.textPrimary, clipPt: cardClip, layer: .baseChrome)
                            lineOrd += 1
                            ly += 19.5
                        }
                        ly += 8
                    }
                }
                ctx.registerHit(HitRegion(id: e.id, rectPt: cardR, clipRectPt: vp, zOrder: 12, role: .row, label: "Agent response", value: String(vis.prefix(80)), groupID: "stream_transcript_scroll", isInteractive: false))

            case .codeDiff(let file, let lines, _):
                ctx.addRect(cardR, radiusPt: 10, fill: codeBg, border: ctx.palette.border, borderWidthPt: 0.75, clipPt: vp, layer: .baseChrome)
                let headR = CGRect(x: cardR.minX, y: cardR.minY, width: cardR.width, height: 34)
                ctx.drawText("DIFF · \(file)", xPt: Float(headR.minX + 14), yPt: Float(headR.midY - 6.5), role: .monoMedium, sizePt: 11.0, color: ctx.palette.textPrimary, maxWidthPt: max(80, headR.width - 210), clipPt: cardClip, layer: .baseChrome)

                let accSel = (e.diffDecision == .accepted)
                let rejSel = (e.diffDecision == .rejected)
                ctx.button(
                    id: "stream_diff_accept",
                    rect: CGRect(x: headR.maxX - 172, y: headR.minY + 5, width: 92, height: 24),
                    label: accSel ? "Accepted" : "Accept",
                    symbol: accSel ? "checkmark" : nil,
                    style: accSel ? .accent : .subtle,
                    isSelected: accSel,
                    isHovered: hoveredID == "stream_diff_accept",
                    fontSizePt: 10.5,
                    radiusPt: 6,
                    clipPt: vp,
                    layer: .cardOverlays,
                    zOrder: 30
                )
                ctx.button(
                    id: "stream_diff_reject",
                    rect: CGRect(x: headR.maxX - 74, y: headR.minY + 5, width: 66, height: 24),
                    label: rejSel ? "Rejected" : "Reject",
                    style: rejSel ? .accent : .subtle,
                    isSelected: rejSel,
                    isHovered: hoveredID == "stream_diff_reject",
                    fontSizePt: 10.5,
                    radiusPt: 6,
                    clipPt: vp,
                    layer: .cardOverlays,
                    zOrder: 30
                )
                ctx.addRect(CGRect(x: cardR.minX + 1, y: headR.maxY, width: cardR.width - 2, height: 0.5), fill: ctx.palette.border, clipPt: cardClip, layer: .baseChrome)

                var dy = headR.maxY + 6
                for line in lines.prefix(e.revealedChars) {
                    let lr = CGRect(x: cardR.minX + 6, y: dy - 1, width: cardR.width - 12, height: 17)
                    let txtCol: SIMD4<Float>
                    if line.hasPrefix("+") {
                        ctx.addRect(lr, radiusPt: 3, fill: SIMD4(0.14, 0.72, 0.36, ctx.palette.isLight ? 0.16 : 0.20), clipPt: cardClip, layer: .baseChrome)
                        txtCol = ctx.palette.isLight ? SIMD4(0.06, 0.44, 0.18, 1) : SIMD4(0.44, 0.94, 0.58, 1)
                    } else if line.hasPrefix("-") {
                        ctx.addRect(lr, radiusPt: 3, fill: SIMD4(0.92, 0.24, 0.24, ctx.palette.isLight ? 0.14 : 0.20), clipPt: cardClip, layer: .baseChrome)
                        txtCol = ctx.palette.isLight ? SIMD4(0.68, 0.12, 0.12, 1) : SIMD4(1.0, 0.52, 0.50, 1)
                    } else if line.hasPrefix("@@") {
                        txtCol = ctx.palette.accent
                    } else {
                        txtCol = ctx.palette.textSecondary
                    }
                    ctx.drawText(line, xPt: Float(lr.minX + 8), yPt: Float(dy), role: .mono, sizePt: 11.0, color: txtCol, maxWidthPt: lr.width - 14, clipPt: cardClip, layer: .baseChrome)
                    dy += 17.0
                }
            }
        }

        // Draw active text selection highlight rects cleanly over the streaming transcript
        if textSelection.hasSelection {
            let selCol = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, ctx.palette.isLight ? 0.24 : 0.34)
            for sr in textSelection.selectionRects(atlas: ctx.atlas) {
                ctx.addRect(sr, radiusPt: 2.5, fill: selCol, clipPt: vp, layer: .cardOverlays)
            }
        }

        // Floating Liquid Glass "Jump to Live Stream ↓" pill whenever the user is scrolled up reading earlier messages
        if !isAutoFollow && scroll.maxOffset > 20 {
            let pillW: CGFloat = 158
            let pillR = CGRect(x: vp.midX - pillW * 0.5, y: vp.maxY - 38, width: pillW, height: 28)
            ctx.addSoftShadow(pillR, radiusPt: 14, sigmaPt: 10, offsetYPt: 4, color: SIMD4(0, 0, 0, 0.28), clipPt: vp, layer: .glassChrome)
            ctx.addLiquidGlass(pillR, radiusPt: 14, clipPt: vp, layer: .glassChrome)
            let lbl = "Jump to live stream"
            let lw = Float(ctx.atlas.measureWidth(text: lbl, role: .semibold, sizePt: 11.5))
            let vib = GlyphVibrancy.glassPrimary(isLightMode: ctx.palette.isLight)
            ctx.drawText(lbl, xPt: Float(pillR.midX) - lw * 0.5 - 6, yPt: Float(pillR.midY - 6.8), role: .semibold, sizePt: 11.5, color: vib.color, clipPt: vp, layer: .glassChrome, vibrancy: vib.vibrancy)
            ctx.drawSymbol("arrow.down", centerXPt: Float(pillR.midX) + lw * 0.5 + 4, centerYPt: Float(pillR.midY), pointSize: 10, role: .bold, color: vib.color, clipPt: vp, layer: .glassChrome, vibrancy: vib.vibrancy)
            ctx.registerHit(HitRegion(id: "stream_jump_live", rectPt: pillR, clipRectPt: vp, zOrder: 80, role: .button, label: "Jump to live stream"))
        }
    }
}
