import CoreGraphics
import Foundation
import QuartzCore
import ZeroKitCore
import simd

/// Deterministic 120 Hz Streaming Agent Transcript inside the Lists tab.
///
/// Proves live-mutation GPU UI invariants that static file viewers never exercise:
/// - **200 / 400 / 800 tok/s incremental tail streaming** into styled Markdown (**bold**,
///   `inline code`, and syntax-highlighted Swift fenced blocks) with a live pulsing caret.
/// - **Multi-turn agent session** with out-of-order parallel tool-call completions & expansions
///   above the viewport while preserving exact **`0.0 pt` scroll-anchor stability**.
/// - **Interactive live unified code diff hunk** with Accept / Reject controls that dynamically
///   update the transcript follow-up state.
/// - **Unified text selection (`⌘C`)** across prose, code, tool output, and diff lines while
///   tokens stream below and tool cards mutate above.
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
        case userPrompt(text: String, revealAtSec: Double)
        case toolCall(name: String, detail: String, outputLines: [String], startAtSec: Double, completeAtSec: Double)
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
        public var animatedHeight: Float = -1
        public var revealAlpha: Float = 0
        fileprivate var cachedLayoutKey: Int = -1
    }

    private enum InlineStyle {
        case plain
        case bold
        case code
    }

    private struct InlineSpan {
        let style: InlineStyle
        let text: String
    }

    private struct StyledProseLine {
        let plainText: String
        let spans: [InlineSpan]
    }

    private enum SwiftTokenKind {
        case plain
        case keyword
        case type
        case string
        case number
        case comment
    }

    private struct SwiftToken {
        let kind: SwiftTokenKind
        let text: String
    }

    public var entries: [Entry] = []
    public var scroll = ScrollAxisState()
    public var isCompactMobile: Bool = false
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
    private var isDraggingScrollbar: Bool = false
    private var scrollbarGrabOffsetY: CGFloat = 0
    private var scrollbarDragMaxOffset: Float = 0
    private var lastScrollbarTrack: CGRect = .zero
    private var lastScrollbarThumb: CGRect = .zero
    private var lastJumpToLiveRect: CGRect = .zero
    private var lastAtlas: GlyphAtlas?
    private var lastViewportClip: CGRect = .zero
    private var lastViewportH: Float = -1
    private var lastLayoutWidth: Float = -1
    private var entryTopY: [Float] = []
    private var totalContentH: Float = 0
    private var anchoredEntryID: String?
    private var anchoredEntryOffsetInViewport: Float = 0
    private var dynamicTurnIndex: Int = 0
    private struct StableMarkdownCache {
        var stableUTF8Offset: Int = 0
        var stableSegments: [StreamSegment] = []
        var lastFullUTF8Count: Int = 0
        var lastStablePrefixChecksum: UInt64 = 0
    }
    private var stableMarkdownCaches: [String: StableMarkdownCache] = [:]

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
        isSelectingText = false
        isDraggingScrollbar = false
        textSelection.clear()
        anchoredEntryID = nil
        lastLayoutWidth = -1
        lastViewportH = -1
        dynamicTurnIndex = 0
        stableMarkdownCaches.removeAll(keepingCapacity: true)

        entries = [
            Entry(
                id: "stream_user_1",
                kind: .userPrompt(
                    text: "Audit ZeroKit's Metal compositor for idle memory leaks and live-resize drawable stalls, then patch the two worst offenders with regression tests.",
                    revealAtSec: 0.0
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_tool_read_comp",
                kind: .toolCall(
                    name: "read_file",
                    detail: "Sources/ZeroKitCore/Compositor/Compositor.swift",
                    outputLines: [
                        "L510: sceneTex & glassMipTex allocated in 256px buckets (.rgba16Float)",
                        "L547: enterIdleMemoryReclaim() marks offscreen targets MTLPurgeableState.volatile",
                        "L1052: 6-mip 13-tap Gaussian pyramid rendered full-mip (zero NaN contamination)"
                    ],
                    startAtSec: 0.0,
                    completeAtSec: 1.2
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
                        "Latching 2 <-> 3 drawables during live resize dropped p95 resize work to 3.07 ms"
                    ],
                    startAtSec: 0.0,
                    completeAtSec: 2.1
                ),
                toolStatus: .running,
                isExpanded: false
            ),
            Entry(
                id: "stream_tool_tests",
                kind: .toolCall(
                    name: "swift_test",
                    detail: "swift test --filter ZeroKitTests (46 GPU/AX/IME invariants)",
                    outputLines: [
                        "Test Case 'test256pxBucketedTargetsZeroReallocDuringRapidResize' passed (0.052s)",
                        "Test Case 'testAppleLiquidGlassCalibrationAndPixelParity' passed (0.010s)",
                        "Executed 46 tests, with 0 failures in 5.42s"
                    ],
                    startAtSec: 0.0,
                    completeAtSec: 3.0
                ),
                toolStatus: .running,
                isExpanded: false
            ),
            Entry(
                id: "stream_asst_1",
                kind: .assistantMarkdown(
                    fullText: """
Found both root causes from the live AGX trace and compositor audit:

1. **193 MiB AGX Idle Heap Trap:** When a text field stays focused, the `0.56 s` caret blink timer submits tiny Metal passes indefinitely, preventing Apple's GPU driver from releasing its resident heap. Settling the caret solid-visible after `10.6 s` drops Metal wakes to true `0 Hz` and releases the App Nap latency exemption `1.5 s` later.
2. **Live-Resize `nextDrawable()` Stalls:** Holding `maximumDrawableCount = 2` saves an extra 4K IOSurface at rest, but during `presentsWithTransaction = true` live resize the WindowServer holds drawable #1 while the active `CATransaction` holds drawable #2. Latching `maximumDrawableCount = 3` strictly inside `viewWillStartLiveResize()` eliminates the stall while keeping idle VRAM lean.

```swift
// Pause CADisplayLink and release App Nap + AGX heap cleanly after 1.5s idle
private func pauseDisplayLinkForIdle() {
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
                        "@@ -751,6 +752,7 @@ private func pauseDisplayLinkForIdle() {",
                        "     let item = DispatchWorkItem { [weak self] in",
                        "         guard let self, self.isIdleSuspended else { return }",
                        "-        self.compositor.enterIdleMemoryReclaim()",
                        "+        self.endAppNapOptOut()",
                        "+        self.compositor.enterIdleMemoryReclaim()",
                        "     }"
                    ],
                    revealAtSec: 1.95
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_asst_2",
                kind: .assistantMarkdown(
                    fullText: """
All **46 automated GPU, accessibility, IME, and pixel-parity tests** pass after applying the patch.

- **Idle footprint:** `0 Hz` display link, `0` active App Nap tokens, offscreen targets & glyph atlas pages marked `MTLPurgeableState.volatile`.
- **120 Hz live resize:** `0` intra-bucket Metal texture allocations and `3.07 ms` p95 frame work across 497k Markdown blocks.
- **Scroll anchoring:** Try scrolling up to inspect `read_file` or clicking any tool card above to expand/collapse it while this stream runs — your viewport stays pinned to the exact pixel (`0.0 pt` drift) and active text selections remain intact.
""",
                    startAtSec: 2.65
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_user_2",
                kind: .userPrompt(
                    text: "Can coding agents verify this live Metal canvas headless in CI without brittle pixel-only screenshots?",
                    revealAtSec: 3.7
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_tool_inspect",
                kind: .toolCall(
                    name: "zerokit_inspect",
                    detail: "--tab lists --submode stream --assert-invariants",
                    outputLines: [
                        "invariants.allPassed: true (non_empty_framebuffer, ax_projection, zero_ghost_clicks, 120hz_budget)",
                        "metrics: cpuEncodeMs=0.09 ms · gpuExecMs=0.46 ms · drawCalls=15",
                        "streamTelemetry: maxAnchorDriftPt=0.0 · anchorAdjustCount=1 · axRoles=22"
                    ],
                    startAtSec: 3.85,
                    completeAtSec: 4.55
                ),
                toolStatus: .running,
                isExpanded: false
            ),
            Entry(
                id: "stream_asst_3",
                kind: .assistantMarkdown(
                    fullText: """
Yes — `--agent-inspect` renders any tab offscreen at `2×` Retina, dumps the full semantic `HitRegion` + `NSAccessibility` hierarchy as JSON, replays `click` / `scroll` / `step` / `resize` / `type` actions by ID, and runs `diagnoseClick` Z-order occlusion checks (also exposed over MCP via `Scripts/zerokit-mcp.py`).
""",
                    startAtSec: 4.15
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_user_3",
                kind: .userPrompt(
                    text: "Now inspect the O(1) Liquid Glass 6-mip blur pyramid and explain how you eliminated NaN contamination on the first resize frame.",
                    revealAtSec: 5.4
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_tool_glass_audit",
                kind: .toolCall(
                    name: "read_file",
                    detail: "Sources/ZeroKitCore/Shaders/ZeroKitShaders.swift (Pass 1B & Mode 5)",
                    outputLines: [
                        "L390: downsample13Tap clamps every sample to isfinite(c) ? c : 0.0 before weighting",
                        "L1850: 6-mip .rgba16Float pyramid @ 0.25x covers unlimited glass cards in O(1) passes",
                        "L2410: Calibrated MaxLuma + FaceColorMatrix -> 0.31 / 255 avg MAE vs macOS 27"
                    ],
                    startAtSec: 5.6,
                    completeAtSec: 7.4
                ),
                toolStatus: .running,
                isExpanded: false
            ),
            Entry(
                id: "stream_tool_vram_trace",
                kind: .toolCall(
                    name: "capture_gpu_metrics",
                    detail: "2560×1600 Retina · 24 overlapping Liquid Glass surfaces",
                    outputLines: [
                        "Render passes: 8 total (O(1) constant across 1..64 glass surfaces)",
                        "Offscreen + drawable VRAM: 51.7 MiB (20.4 MiB 6-mip pyramid + 2x drawables)",
                        "GPU execute time: 0.42 ms p50 · 0.61 ms p95 @ 120 Hz ProMotion"
                    ],
                    startAtSec: 5.75,
                    completeAtSec: 8.6
                ),
                toolStatus: .running,
                isExpanded: false
            ),
            Entry(
                id: "stream_asst_4",
                kind: .assistantMarkdown(
                    fullText: """
The `NaN` mip bug happened whenever a freshly bucketed `.rgba16Float` offscreen target contained uninitialized garbage pixels outside the active viewport sub-rect: the 13-tap Tent/Box filter sampled across the scissor boundary and propagated `NaN` across all 6 mip levels in a single frame.

Two invariants permanently killed it:
1. **Full-mip sanitize pass:** Always clear and render the entire bucketed mip surface (never scissor-crop the blur pyramid), clamping every sample with `isfinite()` before accumulation.
2. **Shared `O(1)` Glass Pyramid:** Because every glass pill, card, toolbar, and N-body SDF dock reads from the exact same 6-mip texture, adding 50 more glass elements adds **zero** extra blur passes — only 1 instanced draw call.

```metal
inline float3 safeSampleScene(texture2d<float> tex, sampler s, float2 uv) {
    float4 c = tex.sample(s, clamp(uv, float2(0.001), float2(0.999)));
    return select(float3(0.0), c.rgb, isfinite(c.rgb));
}
```
""",
                    startAtSec: 6.1
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_diff_2",
                kind: .codeDiff(
                    file: "Sources/ZeroKitCore/Compositor/Compositor.swift",
                    lines: [
                        "@@ -1042,8 +1042,10 @@ private func encodeBlurPyramid(cmd: MTLCommandBuffer) {",
                        "     for mip in 0..<pyramidLevels {",
                        "-        enc.setScissorRect(activeViewportScissor)",
                        "+        // Never scissor-crop mip passes: uninitialized bucket fringes poison 13-tap taps with NaN",
                        "+        let fullMip = MTLScissorRect(x: 0, y: 0, width: mipW, height: mipH)",
                        "+        enc.setScissorRect(fullMip)",
                        "         enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)",
                        "     }"
                    ],
                    revealAtSec: 8.2
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_user_4",
                kind: .userPrompt(
                    text: "How does the 100 MB Markdown viewer stay at 111 FPS on M1 Max with zero blank frames during teleport scrubs and live resize?",
                    revealAtSec: 10.6
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_tool_md_bench",
                kind: .toolCall(
                    name: "run_benchmark",
                    detail: "./Benchmarks/run.sh --corpus 100mb --display 120hz",
                    outputLines: [
                        "ZeroKit (Metal): 221.4 ms open · 111.3 scrub FPS · 0 / 334 blanks · 3.07 ms resize p95 · 4.2 ms search",
                        "AppKit (NSTableView): 225.8 ms open · 88.5 scrub FPS · 0 / 266 blanks · 6.94 ms resize p95 · 18.5 ms search",
                        "O(N/256) chunk prefix-sum reflow across 543,055 blocks: 0.38 ms"
                    ],
                    startAtSec: 10.8,
                    completeAtSec: 12.9
                ),
                toolStatus: .running,
                isExpanded: false
            ),
            Entry(
                id: "stream_asst_5",
                kind: .assistantMarkdown(
                    fullText: """
Three architectural choices keep **100 MB (~497k blocks)** locked near 120 Hz without a single blank frame:

- **`mappedIfSafe` Zero-Copy UTF-8 Index:** Opening 100 MB never allocates 500k Swift `String` objects or `NSAttributedString` buffers — we scan raw UTF-8 byte offsets once and slice only the ~35 visible blocks per frame.
- **`O(N/256)` Chunk Prefix Sums:** Blocks are grouped into 256-block chunks with cached cumulative heights. During live window resize, we recompute chunk heights in `~0.38 ms` and binary-search exact visible Y ranges in `O(log N)`.
- **Synchronous Same-Command-Buffer Rendering:** Visible lines are shaped via CoreText directly into the generational R8/BGRA `GlyphAtlas` and submitted in the exact same `CAMetalLayer` frame — so `blankFrames` is structurally `0 / 334` even during instant scrollbar teleports.
""",
                    startAtSec: 11.4
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_user_5",
                kind: .userPrompt(
                    text: "Keep streaming live diagnostics & stress turns while I scroll up, select code, and test viewport anchor pinning.",
                    revealAtSec: 14.8
                ),
                isExpanded: true
            ),
            Entry(
                id: "stream_asst_6",
                kind: .assistantMarkdown(
                    fullText: """
Streaming continuously now — try scrolling up to Turn 1, dragging a selection across any Swift code block or diff hunk, and clicking any tool card above to expand or collapse it. ZeroKit captures the top visible entry's exact viewport offset before every mutation and restores it to `0.0 pt` drift immediately after layout recomputation.
""",
                    startAtSec: 15.1
                ),
                isExpanded: true
            )
        ]

        // Seed initial state cleanly at t=0.66s (3x 0.22s steps) so opening Lists -> Stream
        // immediately shows live active streaming prose + pulsing cursor + running tools on Frame 0!
        for _ in 0..<3 {
            advanceStream(dt: 0.22)
        }
    }

    public func setSpeed(_ mult: Float) {
        speedMultiplier = max(1.0, min(4.0, mult))
        liveTokensPerSec = Double(200.0 * speedMultiplier)
    }

    public var activeRunningToolCount: Int {
        entries.filter {
            if case .toolCall(_, _, _, let startAt, _) = $0.kind {
                return elapsedSec >= startAt && $0.toolStatus == .running
            }
            return false
        }.count
    }

    public func advanceForDemo(seconds: Double) {
        let steps = max(1, Int((seconds / 0.12).rounded()))
        let stepDt = seconds / Double(steps)
        for _ in 0..<steps {
            _ = advanceStream(dt: stepDt)
        }
        // Snap animated heights so demo screenshots start completely settled
        for i in entries.indices {
            entries[i].animatedHeight = -1
        }
        lastLayoutWidth = -1
    }

    private func appendNextLiveTurn(atSec t0: Double) {
        dynamicTurnIndex += 1
        let turn = dynamicTurnIndex
        let scenarios: [(prompt: String, tool: String, detail: String, out: [String], reply: String)] = [
            (
                "Trace live Metal frame pacing on 120 Hz ProMotion during simultaneous 3D AR Reflow + orb drag (pass #\(turn)).",
                "profile_frame_pacing",
                "Compositor.timingRing · 64-slice 3D crystal typography",
                [
                    "presentedP50Ms=8.32 ms · presentedP95Ms=8.38 ms · presentedP99Ms=8.44 ms",
                    "Glyph atlas pages resident: 2 (zero churn across 64 extrusion slices)",
                    "Ray-plane unprojection round-trip error: 0.00 px"
                ],
                """
**Pass #\(turn) verified:** All 64 depth-extruded crystal glyph slices reuse the exact same instanced GPU vertex buffer with `0.00 ms` extra CPU work. Per-pixel `dfdx`/`dfdy` stroke normals light every curved serif stem smoothly against both the twilight loft window and the warm brass study lamp.

```swift
// Reuses the single live glyph buffer across all 3D AR extrusion passes
let sliceCount = min(72, max(40, Int(extrudePx * 1.25)))
for sIdx in 0..<sliceCount {
    let h = Float(sIdx) / Float(sliceCount)
    drawGlyphPass(stage3D2: SIMD4(h * extrudePx, max(0.002, min(0.996, h)), arStr, extrudePx))
}
```
"""
            ),
            (
                "Verify N-body Liquid Toolbar SDF fusion, capillary ripple decay, and Force Touch haptics (pass #\(turn)).",
                "zerokit_inspect",
                "--tab motion --submode liquid --assert-invariants",
                [
                    "SDF field: 10 live capsules + 3 traveling capillary ripple waves in 1 fragment pass",
                    "Optics: Calibrated macOS 27 MaxLuma + FaceColorMatrix + @2 KeyFillHighlight",
                    "Hit regions: 6 live interactive dock & satellite controls · 0 ghost clicks"
                ],
                """
**Pass #\(turn) green:** Pulling any tool orb out of the Liquid Dock smoothly stretches the `smin` meniscus bridge using our calibrated macOS 27 Liquid Glass pipeline — zero fake spotlight blobs, crisp top/bottom specular rims, and full 40-year Era Morph compatibility (`1984 → 2026`).

- **Anchor stability:** Notice how this new turn streamed smoothly at the bottom while any scrolled-up position stays locked at `0.0 pt` drift.
- **Zero retained views:** Entire transcript, syntax highlighting, tool cards, and diff hunks render inside the single `NSView`.
"""
            ),
            (
                "Run cross-platform iOS 17+ Simulator parity check for ZeroKitCore + ZeroKitIOS (pass #\(turn)).",
                "build_ios_sim",
                "./Scripts/build-ios-sim.sh · arm64-apple-ios17.0-simulator",
                [
                    "ZeroKitCore imports check: 0 AppKit, 0 UIKit, 0 SwiftUI imports",
                    "Precompiled metallibs: macOS + iOS + iOS-Simulator generated cleanly",
                    "ZeroKitIOSShowcase launched: 1 UIView · 120 Hz ProMotion · 0 Hz idle"
                ],
                """
**Pass #\(turn) clean:** The exact same `ZeroKitCore` shaders, generational `GlyphAtlas`, `SpringPhysics`, and `RenderContext` power both macOS and iOS unchanged.

```swift
// Lazy on-demand VoiceOver projection across macOS NSAccessibility & iOS UIAccessibilityElement
ctx.registerHit(HitRegion(id: entry.id, rectPt: cardRect, zOrder: 10, role: .group, label: summary))
```
"""
            )
        ]
        let s = scenarios[(turn - 1) % scenarios.count]
        entries.append(Entry(
            id: "stream_dyn_user_\(turn)",
            kind: .userPrompt(text: s.prompt, revealAtSec: t0),
            isExpanded: true
        ))
        entries.append(Entry(
            id: "stream_dyn_tool_\(turn)",
            kind: .toolCall(name: s.tool, detail: s.detail, outputLines: s.out, startAtSec: t0 + 0.15, completeAtSec: t0 + 1.65),
            toolStatus: .running,
            isExpanded: false
        ))
        entries.append(Entry(
            id: "stream_dyn_asst_\(turn)",
            kind: .assistantMarkdown(fullText: s.reply, startAtSec: t0 + 0.55),
            isExpanded: true
        ))
    }

    /// True if there is a collapsed tool card strictly above the current anchored entry.
    private func hasCollapsedToolAboveAnchor() -> Bool {
        let anchorIdx = anchoredEntryID.flatMap { aid in entries.firstIndex(where: { $0.id == aid }) } ?? entries.count
        for i in 0..<min(anchorIdx, entries.count) {
            if case .toolCall(_, _, _, let startAt, _) = entries[i].kind,
               elapsedSec >= startAt, !entries[i].isExpanded {
                return true
            }
        }
        return false
    }

    /// Deterministically triggers an out-of-order tool-card expansion (or collapse) above the anchored message
    /// (useful both for interactive user demoing and automated `--agent-inspect` / XCTest anchor-drift verification).
    @discardableResult
    public func triggerAboveViewportExpansion() -> Bool {
        captureScrollAnchor()
        let anchorIdx = anchoredEntryID.flatMap { aid in entries.firstIndex(where: { $0.id == aid }) } ?? entries.count
        for i in 0..<min(anchorIdx, entries.count) {
            if case .toolCall(_, _, _, let startAt, _) = entries[i].kind, elapsedSec >= startAt {
                entries[i].toolStatus = .done
                if !entries[i].isExpanded {
                    entries[i].isExpanded = true
                    if lastLayoutWidth > 60 {
                        recomputeLayoutAndPreserveAnchor(widthPt: lastLayoutWidth, atlas: lastAtlas, snapAnimations: true)
                    }
                    return true
                }
            }
        }
        // If all tool cards above anchor are already expanded, toggle the first one above anchor to verify shrink/grow anchor stability
        for i in 0..<min(anchorIdx, entries.count) {
            if case .toolCall(_, _, _, let startAt, _) = entries[i].kind, elapsedSec >= startAt {
                entries[i].isExpanded.toggle()
                if lastLayoutWidth > 60 {
                    recomputeLayoutAndPreserveAnchor(widthPt: lastLayoutWidth, atlas: lastAtlas, snapAnimations: true)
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
        // Smoothly glide card heights & reveal opacity at 120 Hz so newly arriving cards, growing code blocks,
        // and expanding/collapsing tool cards flow smoothly like silk instead of popping in 1 frame!
        let heightK = 1.0 - expf(-max(0.001, dt) * 18.0)
        let alphaK = 1.0 - expf(-max(0.001, dt) * 14.0)
        var animMoved = false
        for i in entries.indices {
            let targetH = entries[i].measuredHeight
            if entries[i].animatedHeight < 0 {
                entries[i].animatedHeight = targetH
                entries[i].revealAlpha = targetH > 1 ? 1.0 : 0.0
                continue
            }
            let diffH = targetH - entries[i].animatedHeight
            if abs(diffH) > 0.25 {
                entries[i].animatedHeight += diffH * heightK
                animMoved = true
            } else if entries[i].animatedHeight != targetH {
                entries[i].animatedHeight = targetH
                animMoved = true
            }
            let targetA: Float = targetH > 1 ? 1.0 : 0.0
            let diffA = targetA - entries[i].revealAlpha
            if abs(diffA) > 0.005 {
                entries[i].revealAlpha += diffA * alphaK
                animMoved = true
            } else if entries[i].revealAlpha != targetA {
                entries[i].revealAlpha = targetA
            }
        }
        if animMoved && lastLayoutWidth > 60 {
            updateAnimatedLayoutAndScroll(dt: dt)
            active = true
        } else if isAutoFollow && abs(scroll.maxOffset - scroll.offset) > 0.4 {
            let scrollK = 1.0 - expf(-max(0.001, dt) * 16.0)
            scroll.snapTo(scroll.offset + (scroll.maxOffset - scroll.offset) * scrollK)
            active = true
        }
        return active
    }

    private func effectiveAssistantText(for entry: Entry) -> String {
        guard case .assistantMarkdown(let fullText, _) = entry.kind else { return "" }
        if entry.id == "stream_asst_2",
           let diff = entries.first(where: { $0.id == "stream_diff_1" }),
           diff.diffDecision == .rejected {
            return """
**Patch rejected** — reverted the proposed `ZeroKitCanvasView.swift` App Nap release diff.

- Existing idle reclaim behavior remains unchanged; click **Accept** on the diff card above at any time to re-apply the patch and re-run the `46` automated invariants.
- **Scroll anchoring:** Viewport pinning (`0.0 pt` drift) and live text selection remain active across dynamic transcript mutations.
"""
        }
        return fullText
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
            case .userPrompt(_, let revealAt):
                if elapsedSec < revealAt {
                    anyIncomplete = true
                } else if entries[i].revealedChars == 0 {
                    entries[i].revealedChars = 1
                    mutated = true
                }
            case .toolCall(_, _, _, let startAt, let completeAt):
                if elapsedSec < startAt {
                    anyIncomplete = true
                } else {
                    if entries[i].revealedChars == 0 {
                        entries[i].revealedChars = 1
                        mutated = true
                    }
                    if entries[i].toolStatus == .running {
                        if elapsedSec >= completeAt {
                            entries[i].toolStatus = .done
                            entries[i].isExpanded = true
                            mutated = true
                        } else {
                            anyIncomplete = true
                        }
                    }
                }
            case .assistantMarkdown(_, let startAt):
                let fullText = effectiveAssistantText(for: entries[i])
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

        // Continuously extend the live showcase stream with realistic fresh turns (up to 48 turns) so the
        // Lists -> Stream demo never dries up while showcasing 120 Hz streaming, text selection & 0.0 pt anchor pinning!
        if !anyIncomplete && dynamicTurnIndex < 48 {
            appendNextLiveTurn(atSec: elapsedSec + 0.15)
            anyIncomplete = true
            mutated = true
        }

        // Recompute streamed token count
        var chars = 0
        for e in entries {
            switch e.kind {
            case .assistantMarkdown:
                let full = effectiveAssistantText(for: e)
                chars += min(e.revealedChars, full.count)
            case .codeDiff(_, let lines, _):
                for l in lines.prefix(e.revealedChars) { chars += l.count }
            case .toolCall(_, _, let out, _, _):
                if e.toolStatus == .done {
                    for l in out { chars += l.count }
                }
            case .userPrompt:
                break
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

    public func handleVerticalScrollInput(
        deltaY: Float,
        isTouchMayBegin: Bool,
        isTouchActive: Bool,
        isTouchEnded: Bool,
        isMomentum: Bool,
        isMomentumEnded: Bool,
        isDiscrete: Bool,
        now: CFAbsoluteTime
    ) {
        if deltaY < -0.5 {
            isAutoFollow = false
        }
        scroll.applyScrollInput(
            delta: deltaY,
            isTouchActive: isTouchActive,
            isTouchEnded: isTouchEnded,
            isMomentum: isMomentum,
            isMomentumEnded: isMomentumEnded,
            isDiscrete: isDiscrete,
            isTouchMayBegin: isTouchMayBegin,
            allowBounce: true,
            now: now
        )
        if scroll.offset >= max(0, scroll.maxOffset - 6) && deltaY > 0.5 {
            isAutoFollow = true
        }
        captureScrollAnchor()
    }

    public func handleTouchScroll(deltaY: Float, began: Bool, ended: Bool, releaseVelocityY: Float = 0) {
        if began {
            // Touching moving content immediately arrests stale fling momentum
            scroll.velocity = 0
        }
        if deltaY < -0.5 || (ended && releaseVelocityY < -60) {
            isAutoFollow = false
        }
        scroll.applyDelta(deltaY, isPreciseTrackpad: true, isGestureBegan: began, isGestureEnded: ended)
        if ended {
            scroll.velocity = abs(releaseVelocityY) > 60 ? releaseVelocityY : 0
        }
        if scroll.offset >= max(0, scroll.maxOffset - 8) && (deltaY > 0.5 || releaseVelocityY > 60) {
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
        if id == "stream_diff_accept" || id.hasPrefix("stream_diff_accept_") {
            let targetID = (id == "stream_diff_accept") ? "stream_diff_1" : String(id.dropFirst("stream_diff_accept_".count))
            captureScrollAnchor()
            for i in entries.indices where entries[i].id == targetID {
                entries[i].diffDecision = .accepted
            }
            if lastLayoutWidth > 60 {
                recomputeLayoutAndPreserveAnchor(widthPt: lastLayoutWidth, atlas: lastAtlas)
            }
            return true
        }
        if id == "stream_diff_reject" || id.hasPrefix("stream_diff_reject_") {
            let targetID = (id == "stream_diff_reject") ? "stream_diff_1" : String(id.dropFirst("stream_diff_reject_".count))
            captureScrollAnchor()
            for i in entries.indices where entries[i].id == targetID {
                entries[i].diffDecision = .rejected
            }
            if lastLayoutWidth > 60 {
                recomputeLayoutAndPreserveAnchor(widthPt: lastLayoutWidth, atlas: lastAtlas)
            }
            return true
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
        // Scrollbar thumb / track hit check first
        if scroll.maxOffset > 1, lastScrollbarTrack.insetBy(dx: -6, dy: 0).contains(pointPt) {
            isDraggingScrollbar = true
            isAutoFollow = false
            scrollbarDragMaxOffset = scroll.maxOffset
            if lastScrollbarThumb.insetBy(dx: -6, dy: -2).contains(pointPt) {
                scrollbarGrabOffsetY = pointPt.y - lastScrollbarThumb.minY
            } else {
                scrollbarGrabOffsetY = lastScrollbarThumb.height * 0.5
                applyScrollbarDrag(pointY: pointPt.y)
            }
            captureScrollAnchor()
            return true
        }

        guard lastViewportClip.contains(pointPt), let atlas = lastAtlas else {
            textSelection.clear()
            return false
        }
        // Let floating "Jump to live stream" pill win cleanly over underlying selectable text!
        if !isAutoFollow && !lastJumpToLiveRect.isEmpty && lastJumpToLiveRect.insetBy(dx: -4, dy: -4).contains(pointPt) {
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
        if isDraggingScrollbar {
            applyScrollbarDrag(pointY: pointPt.y)
            return
        }
        if isSelectingText, let atlas = lastAtlas {
            textSelection.updateDrag(at: pointPt, atlas: atlas)
        }
    }

    public func handlePointerUp() {
        if isDraggingScrollbar {
            isDraggingScrollbar = false
            if scroll.offset >= max(0, scroll.maxOffset - 4) {
                isAutoFollow = true
            }
            captureScrollAnchor()
        }
        if isSelectingText {
            isSelectingText = false
            textSelection.endDrag()
        }
    }

    private func applyScrollbarDrag(pointY: CGFloat) {
        let usable = max(1, lastScrollbarTrack.height - lastScrollbarThumb.height)
        let frac = max(0, min(1, Float((pointY - lastScrollbarTrack.minY - scrollbarGrabOffsetY) / usable)))
        scroll.snapTo(frac * scrollbarDragMaxOffset)
        if scroll.offset < max(0, scrollbarDragMaxOffset - 6) {
            isAutoFollow = false
        }
        captureScrollAnchor()
    }

    public func selectedText() -> String {
        guard textSelection.hasSelection else { return "" }
        return textSelection.selectedText { [weak self] idx in
            self?.plainText(for: idx) ?? ""
        }
    }

    /// Returns the exact clean rendered text matching the registered `SelectableLine`s (no raw `**`/backtick mismatch).
    public func plainText(for entryIndex: Int) -> String {
        guard entryIndex >= 0 && entryIndex < entries.count else { return "" }
        let e = entries[entryIndex]
        switch e.kind {
        case .userPrompt(let t, _):
            return t
        case .toolCall(_, _, let lines, _, _):
            return e.isExpanded ? lines.joined(separator: "\n") : ""
        case .assistantMarkdown:
            let full = effectiveAssistantText(for: e)
            let vis = String(full.prefix(min(e.revealedChars, full.count)))
            let segs = splitMarkdownSegmentsIncremental(entryID: e.id, text: vis)
            return segs.map { seg in
                seg.isCode ? seg.text : stripInlineMarkdown(seg.text)
            }.joined(separator: "\n")
        case .codeDiff(_, let lines, _):
            return lines.prefix(e.revealedChars).joined(separator: "\n")
        }
    }

    private func isStreamComplete() -> Bool {
        for e in entries {
            switch e.kind {
            case .userPrompt(_, let revealAt):
                if elapsedSec < revealAt { return false }
            case .toolCall:
                if e.toolStatus == .running { return false }
            case .assistantMarkdown:
                let full = effectiveAssistantText(for: e)
                if e.revealedChars < full.count { return false }
            case .codeDiff(_, let lines, _):
                if e.revealedChars < lines.count { return false }
            }
        }
        return true
    }

    // MARK: - Deterministic Layout & Zero-Drift Scroll Anchor Math

    public func captureScrollAnchor() {
        guard !entries.isEmpty, entryTopY.count == entries.count else { return }
        let curScroll = scroll.offset
        let vpH = max(isCompactMobile ? 40 : 200, Float(lastViewportClip.height))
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
            if entries[i].measuredHeight > 1 && bot > curScroll + 2 {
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

    public func recomputeLayoutAndPreserveAnchor(widthPt: Float, atlas: GlyphAtlas?, snapAnimations: Bool = false) {
        let oldAnchorID = anchoredEntryID
        let oldAnchorIdx = oldAnchorID.flatMap { aid in entries.firstIndex(where: { $0.id == aid }) }
        let oldAnchorScreenY: Float? = oldAnchorIdx.flatMap { idx in
            idx < entryTopY.count ? (entryTopY[idx] - scroll.offset) : nil
        }
        let wasFollowing = isAutoFollow
        let isInitialLayout = (lastLayoutWidth < 0 || snapAnimations)

        let padTop: Float = 14
        let gap: Float = 12
        var curY: Float = padTop
        entryTopY = Array(repeating: 0, count: entries.count)

        for i in entries.indices {
            entryTopY[i] = curY
            let h: Float
            let widthKey = Int(widthPt.rounded())
            var hasher = Hasher()
            hasher.combine(widthKey)
            hasher.combine(isCompactMobile)
            hasher.combine(atlas != nil)
            hasher.combine(entries[i].revealedChars)
            hasher.combine(entries[i].isExpanded)
            hasher.combine(entries[i].diffDecision)
            // For stream_asst_2, also depend on stream_diff_1 decision
            if entries[i].id == "stream_asst_2", let d1 = entries.first(where: { $0.id == "stream_diff_1" }) {
                hasher.combine(d1.diffDecision)
            }
            let key = hasher.finalize()
            if entries[i].cachedLayoutKey == key && entries[i].measuredHeight > 0 {
                h = entries[i].measuredHeight
            } else {
                h = measureEntryHeight(entries[i], cardWidthPt: widthPt, atlas: atlas)
                entries[i].measuredHeight = h
                entries[i].cachedLayoutKey = key
            }
            if isInitialLayout || entries[i].animatedHeight < 0 {
                entries[i].animatedHeight = h
                entries[i].revealAlpha = h > 1 ? 1.0 : 0.0
            } else if entries[i].animatedHeight <= 0.5 && h > 1 {
                // Seed newly revealed card at a compact initial height so it glides open smoothly over ~120ms!
                entries[i].animatedHeight = min(h, 14.0)
                entries[i].revealAlpha = 0.05
            }
            let visH = entries[i].animatedHeight
            if visH > 1 {
                curY += visH + gap
            }
        }
        let vpH = max(isCompactMobile ? 40 : 200, Float(lastViewportClip.height))
        if isCompactMobile {
            let trimmedY = curY > padTop ? (curY - gap) : curY
            let bottomPad: Float = vpH < 160 ? 6 : 40
            totalContentH = trimmedY + bottomPad
        } else {
            totalContentH = curY + 56
        }
        lastLayoutWidth = widthPt
        lastViewportH = vpH
        scroll.updateExtents(content: totalContentH, viewport: vpH)

        if wasFollowing {
            if isInitialLayout {
                scroll.snapTo(scroll.maxOffset)
            }
        } else if let idx = oldAnchorIdx, let prevRelY = oldAnchorScreenY {
            let rawDesired = entryTopY[idx] - prevRelY
            let desiredOffset = max(0, min(scroll.maxOffset, rawDesired))
            let offsetDelta = abs(desiredOffset - scroll.offset)
            if offsetDelta > 0.01 {
                // Adjust offset directly so active drags and fling momentum are NEVER terminated by anchor compensation!
                scroll.offset = desiredOffset
            }
            let newRelY = entryTopY[idx] - scroll.offset
            let drift = abs(newRelY - prevRelY)
            // Only count & measure adjustments when scroll bounds permit exact pinning (unclamped)
            if rawDesired >= 0 && rawDesired <= scroll.maxOffset {
                if offsetDelta > 0.01 {
                    lastAnchorAdjustCount += 1
                }
                maxAnchorDriftPt = max(maxAnchorDriftPt, drift)
            }
        }
    }

    private func updateAnimatedLayoutAndScroll(dt: Float) {
        let oldAnchorID = anchoredEntryID
        let oldAnchorIdx = oldAnchorID.flatMap { aid in entries.firstIndex(where: { $0.id == aid }) }
        let oldAnchorScreenY: Float? = oldAnchorIdx.flatMap { idx in
            idx < entryTopY.count ? (entryTopY[idx] - scroll.offset) : nil
        }

        let padTop: Float = 14
        let gap: Float = 12
        var curY: Float = padTop
        if entryTopY.count != entries.count {
            entryTopY = Array(repeating: 0, count: entries.count)
        }
        for i in entries.indices {
            entryTopY[i] = curY
            let visH = max(0, entries[i].animatedHeight)
            if visH > 1 {
                curY += visH + gap
            }
        }
        let vpH = max(isCompactMobile ? 40 : 200, Float(lastViewportClip.height))
        if isCompactMobile {
            let trimmedY = curY > padTop ? (curY - gap) : curY
            let bottomPad: Float = vpH < 160 ? 6 : 40
            totalContentH = trimmedY + bottomPad
        } else {
            totalContentH = curY + 56
        }
        scroll.updateExtents(content: totalContentH, viewport: vpH)

        if isAutoFollow {
            let k = 1.0 - expf(-max(0.001, dt) * 16.0)
            let nextOff = scroll.offset + (scroll.maxOffset - scroll.offset) * k
            scroll.snapTo(abs(scroll.maxOffset - nextOff) < 0.35 ? scroll.maxOffset : nextOff)
        } else if let idx = oldAnchorIdx, let prevRelY = oldAnchorScreenY {
            let rawDesired = entryTopY[idx] - prevRelY
            let desiredOffset = max(0, min(scroll.maxOffset, rawDesired))
            if abs(desiredOffset - scroll.offset) > 0.01 {
                scroll.offset = desiredOffset
            }
            let drift = abs((entryTopY[idx] - scroll.offset) - prevRelY)
            if rawDesired >= 0 && rawDesired <= scroll.maxOffset {
                maxAnchorDriftPt = max(maxAnchorDriftPt, drift)
            }
        }
    }

    private static let codeBoxVerticalPadding: Float = 18.0
    private static let codeLineHeight: Float = 16.5
    private static let codeBoxBottomGap: Float = 10.0

    private static let mobileCodeBoxVerticalPadding: Float = 16.0
    private static let mobileCodeLineHeight: Float = 15.5
    private static let mobileCodeBoxBottomGap: Float = 8.0

    private func wrapMonoLine(_ line: String, maxWidthPt: Float, sizePt: CGFloat, atlas: GlyphAtlas?) -> [String] {
        let maxW = max(80.0, maxWidthPt)
        let measure: (String) -> Float = { s in
            if let atlas {
                return Float(atlas.measureWidth(text: s, role: .mono, sizePt: sizePt))
            }
            return Float(s.count) * Float(sizePt) * 0.62
        }
        if line.isEmpty || measure(line) <= maxW {
            return [line]
        }
        var out: [String] = []
        var remaining = line[...]
        while !remaining.isEmpty {
            let remStr = String(remaining)
            if measure(remStr) <= maxW {
                out.append(remStr)
                break
            }
            // Binary search longest prefix fitting maxW
            let chars = Array(remaining)
            var lo = 1, hi = chars.count
            while lo < hi {
                let mid = (lo + hi + 1) >> 1
                if measure(String(chars[0..<mid])) <= maxW {
                    lo = mid
                } else {
                    hi = mid - 1
                }
            }
            var split = max(1, lo)
            // Prefer breaking cleanly after space, comma, dot, or '(' if within last 40% of the line
            let minSoft = max(1, Int(Double(split) * 0.58))
            var softBreak: Int? = nil
            for k in stride(from: split, through: minSoft, by: -1) {
                let c = chars[k - 1]
                if c == " " || c == "," || c == "." || c == "(" || c == ":" || c == "/" {
                    softBreak = k
                    break
                }
            }
            if let sb = softBreak, sb < chars.count {
                split = sb
            }
            out.append(String(chars[0..<split]))
            remaining = String(chars[split...])[...]
        }
        return out
    }

    private func wrapSwiftCodeLine(_ line: String, maxWidthPt: Float, sizePt: CGFloat, atlas: GlyphAtlas?) -> [[SwiftToken]] {
        let wrappedStrings = wrapMonoLine(line, maxWidthPt: maxWidthPt, sizePt: sizePt, atlas: atlas)
        if wrappedStrings.count <= 1 {
            return [tokenizeSwiftLine(line)]
        }
        // Tokenize full line first, then slice token ranges across the wrapped string lengths so comments/strings/keywords keep exact colors!
        let fullTokens = tokenizeSwiftLine(line)
        var lines: [[SwiftToken]] = []
        lines.reserveCapacity(wrappedStrings.count)
        var tokIdx = 0
        var tokCharOffset = 0
        let tokenChars = fullTokens.map { Array($0.text) }

        for ws in wrappedStrings {
            var needed = ws.count
            var row: [SwiftToken] = []
            while needed > 0 && tokIdx < fullTokens.count {
                let avail = tokenChars[tokIdx].count - tokCharOffset
                let take = min(needed, avail)
                if take > 0 {
                    let slice = String(tokenChars[tokIdx][tokCharOffset..<(tokCharOffset + take)])
                    row.append(SwiftToken(kind: fullTokens[tokIdx].kind, text: slice))
                    tokCharOffset += take
                    needed -= take
                }
                if tokCharOffset >= tokenChars[tokIdx].count {
                    tokIdx += 1
                    tokCharOffset = 0
                }
            }
            lines.append(row)
        }
        return lines
    }

    private func measureEntryHeight(_ e: Entry, cardWidthPt: Float, atlas: GlyphAtlas?) -> Float {
        if isCompactMobile {
            switch e.kind {
            case .userPrompt(let text, let revealAt):
                if elapsedSec < revealAt { return 0 }
                let lines = wrapLines(text, widthPt: cardWidthPt - 24, role: .medium, sizePt: 13.0, atlas: atlas)
                return 28 + Float(max(1, lines.count)) * 19.5 + 10
            case .toolCall(_, _, let outLines, let startAt, _):
                if elapsedSec < startAt { return 0 }
                let base: Float = 44
                if !e.isExpanded { return base }
                var visLineCount = 0
                let toolW = max(120, cardWidthPt - 36)
                for ol in outLines {
                    visLineCount += max(1, wrapMonoLine(ol, maxWidthPt: toolW, sizePt: 10.0, atlas: atlas).count)
                }
                return base + 8 + Float(max(1, visLineCount)) * 15.5 + 12
            case .assistantMarkdown:
                let full = effectiveAssistantText(for: e)
                let vis = String(full.prefix(min(e.revealedChars, full.count)))
                if vis.isEmpty { return 0 }
                let blocks = splitMarkdownSegmentsIncremental(entryID: e.id, text: vis)
                var h: Float = 26
                let codeW = max(120, cardWidthPt - 36)
                for b in blocks {
                    if b.isCode {
                        let rawLines = b.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                        var cLines = 0
                        for rl in rawLines {
                            cLines += max(1, wrapMonoLine(rl, maxWidthPt: codeW, sizePt: 10.5, atlas: atlas).count)
                        }
                        h += Self.mobileCodeBoxVerticalPadding + Float(max(1, cLines)) * Self.mobileCodeLineHeight + Self.mobileCodeBoxBottomGap
                    } else {
                        let lines = layoutProseLines(b.text, widthPt: cardWidthPt - 24, atlas: atlas)
                        h += Float(max(1, lines.count)) * 19.5 + 6
                    }
                }
                return h + 8
            case .codeDiff(_, let lines, _):
                if e.revealedChars == 0 { return 0 }
                let diffW = max(120, cardWidthPt - 26)
                var visRows = 0
                for line in lines.prefix(e.revealedChars) {
                    visRows += max(1, wrapMonoLine(line, maxWidthPt: diffW, sizePt: 10.0, atlas: atlas).count)
                }
                return 42 + Float(max(1, visRows)) * 15.5 + 12
            }
        }
        switch e.kind {
        case .userPrompt(let text, let revealAt):
            if elapsedSec < revealAt { return 0 }
            let lines = wrapLines(text, widthPt: cardWidthPt - 28, role: .medium, sizePt: 13.0, atlas: atlas)
            return 28 + Float(max(1, lines.count)) * 19.5 + 12
        case .toolCall(_, _, let outLines, let startAt, _):
            if elapsedSec < startAt { return 0 }
            let base: Float = 42
            if !e.isExpanded { return base }
            return base + 8 + Float(max(1, outLines.count)) * 17.0 + 12
        case .assistantMarkdown:
            let full = effectiveAssistantText(for: e)
            let vis = String(full.prefix(min(e.revealedChars, full.count)))
            if vis.isEmpty { return 0 }
            let blocks = splitMarkdownSegmentsIncremental(entryID: e.id, text: vis)
            var h: Float = 26
            for b in blocks {
                if b.isCode {
                    let cLines = max(1, b.text.split(separator: "\n", omittingEmptySubsequences: false).count)
                    h += Self.codeBoxVerticalPadding + Float(cLines) * Self.codeLineHeight + Self.codeBoxBottomGap
                } else {
                    let lines = layoutProseLines(b.text, widthPt: cardWidthPt - 28, atlas: atlas)
                    h += Float(max(1, lines.count)) * 19.5 + 8
                }
            }
            return h + 8
        case .codeDiff(_, _, _):
            if e.revealedChars == 0 { return 0 }
            return 38 + Float(e.revealedChars) * 17.0 + 12
        }
    }

    private struct StreamSegment: Equatable {
        let isCode: Bool
        let text: String
    }

    private func fnv1aPrefix(_ s: String, utf8Length: Int) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        var remaining = utf8Length
        for b in s.utf8 {
            if remaining <= 0 { break }
            h ^= UInt64(b)
            h &*= 0x100000001b3
            remaining -= 1
        }
        return h
    }

    private func appendMergedSegments(_ incoming: [StreamSegment], into out: inout [StreamSegment]) {
        for seg in incoming {
            if !seg.isCode, let last = out.last, !last.isCode {
                out[out.count - 1] = StreamSegment(isCode: false, text: last.text + "\n" + seg.text)
            } else {
                out.append(seg)
            }
        }
    }

    /// Incremental O(tail) Markdown segment splitter powered by `MarkdownStreamingSplitter`.
    /// Caches completed top-level blocks before the latest safe blank-line boundary and only
    /// re-splits the active streaming tail as new tokens arrive.
    private func splitMarkdownSegmentsIncremental(entryID: String, text: String) -> [StreamSegment] {
        let utf8Count = text.utf8.count
        var cache = stableMarkdownCaches[entryID] ?? StableMarkdownCache()

        // Reset cache if text shrank or prefix mutated (e.g. diff decision replaced text).
        if cache.stableUTF8Offset > utf8Count || utf8Count < cache.lastFullUTF8Count
            || (cache.stableUTF8Offset > 0 && fnv1aPrefix(text, utf8Length: cache.stableUTF8Offset) != cache.lastStablePrefixChecksum) {
            cache = StableMarkdownCache()
        }

        let scanStart = cache.stableUTF8Offset
        guard case .split(let newStableOffset) = MarkdownStreamingSplitter.findStableStreamingSplitUTF8Offset(
            text,
            fromUTF8Offset: scanStart
        ) else {
            stableMarkdownCaches[entryID] = StableMarkdownCache()
            return splitMarkdownSegments(text)
        }

        if newStableOffset > cache.stableUTF8Offset {
            let oldIdx = text.utf8.index(text.utf8.startIndex, offsetBy: cache.stableUTF8Offset)
            let newIdx = text.utf8.index(text.utf8.startIndex, offsetBy: newStableOffset)
            let newlyCommitted = String(text[oldIdx..<newIdx])
            let committedSegs = splitMarkdownSegments(newlyCommitted)
            appendMergedSegments(committedSegs, into: &cache.stableSegments)
            cache.stableUTF8Offset = newStableOffset
            cache.lastStablePrefixChecksum = fnv1aPrefix(text, utf8Length: newStableOffset)
        }
        cache.lastFullUTF8Count = utf8Count
        stableMarkdownCaches[entryID] = cache

        let tailIdx = text.utf8.index(text.utf8.startIndex, offsetBy: cache.stableUTF8Offset)
        let tailStr = String(text[tailIdx...])
        if tailStr.isEmpty {
            return cache.stableSegments
        }
        var combined = cache.stableSegments
        appendMergedSegments(splitMarkdownSegments(tailStr), into: &combined)
        return combined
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
                } else {
                    // Only the fence header like "swift" has streamed so far
                    continue
                }
            }
            let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                out.append(StreamSegment(isCode: idx % 2 == 1, text: trimmed))
            }
        }
        return out
    }

    // MARK: - Single-Source-of-Truth Inline Markdown & Swift Syntax Highlighting

    private func parseInlineSpans(_ raw: String) -> [InlineSpan] {
        var spans: [InlineSpan] = []
        var i = raw.startIndex
        var buf = ""
        var style: InlineStyle = .plain

        func flush() {
            if !buf.isEmpty {
                spans.append(InlineSpan(style: style, text: buf))
                buf.removeAll(keepingCapacity: true)
            }
        }

        while i < raw.endIndex {
            let ch = raw[i]
            if style != .code && ch == "*" {
                let next = raw.index(after: i)
                if next < raw.endIndex && raw[next] == "*" {
                    flush()
                    style = (style == .bold) ? .plain : .bold
                    i = raw.index(after: next)
                    continue
                }
            }
            if ch == "`" {
                flush()
                style = (style == .code) ? .plain : .code
                i = raw.index(after: i)
                continue
            }
            buf.append(ch)
            i = raw.index(after: i)
        }
        flush()
        return spans
    }

    private func stripInlineMarkdown(_ raw: String) -> String {
        parseInlineSpans(raw).map(\.text).joined()
    }

    private func fontRole(for style: InlineStyle) -> (FontRole, CGFloat) {
        switch style {
        case .plain: return (.regular, 13.0)
        case .bold: return (.semibold, 13.0)
        case .code: return (.monoMedium, 11.5)
        }
    }

    private func measureSpanWidth(_ span: InlineSpan, atlas: GlyphAtlas?) -> Float {
        let (role, sz) = fontRole(for: span.style)
        let pad: Float = (span.style == .code) ? 8.0 : 0.0
        if let atlas {
            return Float(atlas.measureWidth(text: span.text, role: role, sizePt: sz)) + pad
        }
        return Float(span.text.count) * (span.style == .code ? 7.0 : 7.2) + pad
    }

    private func layoutProseLines(_ raw: String, widthPt: Float, atlas: GlyphAtlas?) -> [StyledProseLine] {
        let maxW = max(120, widthPt)
        var out: [StyledProseLine] = []

        for para in raw.components(separatedBy: "\n") {
            if para.isEmpty {
                out.append(StyledProseLine(plainText: "", spans: []))
                continue
            }
            let rawSpans = parseInlineSpans(para)
            // Split each span into word + trailing-space pieces so wrapping respects exact inline styles
            var pieces: [InlineSpan] = []
            for sp in rawSpans {
                if sp.style == .code {
                    pieces.append(sp)
                } else {
                    var cur = ""
                    for ch in sp.text {
                        cur.append(ch)
                        if ch == " " {
                            pieces.append(InlineSpan(style: sp.style, text: cur))
                            cur.removeAll(keepingCapacity: true)
                        }
                    }
                    if !cur.isEmpty {
                        pieces.append(InlineSpan(style: sp.style, text: cur))
                    }
                }
            }

            var lineSpans: [InlineSpan] = []
            var lineW: Float = 0

            func commitLine() {
                // Merge adjacent spans of the same style for minimal draw calls
                var merged: [InlineSpan] = []
                for s in lineSpans {
                    if let last = merged.last, last.style == s.style && s.style != .code {
                        merged[merged.count - 1] = InlineSpan(style: last.style, text: last.text + s.text)
                    } else {
                        merged.append(s)
                    }
                }
                let plain = merged.map(\.text).joined().trimmingCharacters(in: .whitespaces)
                out.append(StyledProseLine(plainText: plain, spans: merged))
                lineSpans.removeAll(keepingCapacity: true)
                lineW = 0
            }

            for piece in pieces {
                let pw = measureSpanWidth(piece, atlas: atlas)
                if !lineSpans.isEmpty && lineW + pw > maxW {
                    commitLine()
                    let trimmedStart = piece.style == .code ? piece.text : String(piece.text.drop(while: { $0 == " " }))
                    if !trimmedStart.isEmpty {
                        let cleanPiece = InlineSpan(style: piece.style, text: trimmedStart)
                        lineSpans.append(cleanPiece)
                        lineW = measureSpanWidth(cleanPiece, atlas: atlas)
                    }
                } else {
                    lineSpans.append(piece)
                    lineW += pw
                }
            }
            if !lineSpans.isEmpty {
                commitLine()
            }
        }
        return out
    }

    private static let swiftKeywords: Set<String> = [
        "func", "private", "public", "let", "var", "guard", "else", "return",
        "self", "true", "false", "weak", "in", "if", "for", "switch", "case"
    ]

    private static let swiftTypes: Set<String> = [
        "DispatchQueue", "DispatchWorkItem", "Bool", "Float", "Double", "Int",
        "MTLPurgeableState", "ZeroKitCanvasView", "Compositor"
    ]

    private func tokenizeSwiftLine(_ line: String) -> [SwiftToken] {
        // Handle full or trailing line comments first
        if let commentRange = line.range(of: "//") {
            let prefix = String(line[..<commentRange.lowerBound])
            let comment = String(line[commentRange.lowerBound...])
            var tokens = prefix.isEmpty ? [] : tokenizeSwiftCodeChunk(prefix)
            tokens.append(SwiftToken(kind: .comment, text: comment))
            return tokens
        }
        return tokenizeSwiftCodeChunk(line)
    }

    private func tokenizeSwiftCodeChunk(_ chunk: String) -> [SwiftToken] {
        var tokens: [SwiftToken] = []
        var i = chunk.startIndex

        while i < chunk.endIndex {
            let ch = chunk[i]
            if ch == "\"" {
                var j = chunk.index(after: i)
                while j < chunk.endIndex && chunk[j] != "\"" {
                    if chunk[j] == "\\" && chunk.index(after: j) < chunk.endIndex {
                        j = chunk.index(after: j)
                    }
                    j = chunk.index(after: j)
                }
                if j < chunk.endIndex { j = chunk.index(after: j) }
                tokens.append(SwiftToken(kind: .string, text: String(chunk[i..<j])))
                i = j
            } else if ch.isLetter || ch == "_" {
                var j = chunk.index(after: i)
                while j < chunk.endIndex && (chunk[j].isLetter || chunk[j].isNumber || chunk[j] == "_") {
                    j = chunk.index(after: j)
                }
                let word = String(chunk[i..<j])
                if Self.swiftKeywords.contains(word) {
                    tokens.append(SwiftToken(kind: .keyword, text: word))
                } else if Self.swiftTypes.contains(word) {
                    tokens.append(SwiftToken(kind: .type, text: word))
                } else {
                    tokens.append(SwiftToken(kind: .plain, text: word))
                }
                i = j
            } else if ch.isNumber {
                var j = chunk.index(after: i)
                while j < chunk.endIndex && (chunk[j].isNumber || chunk[j] == ".") {
                    j = chunk.index(after: j)
                }
                tokens.append(SwiftToken(kind: .number, text: String(chunk[i..<j])))
                i = j
            } else {
                var j = chunk.index(after: i)
                while j < chunk.endIndex && !(chunk[j].isLetter || chunk[j].isNumber || chunk[j] == "_" || chunk[j] == "\"") {
                    j = chunk.index(after: j)
                }
                tokens.append(SwiftToken(kind: .plain, text: String(chunk[i..<j])))
                i = j
            }
        }
        return tokens
    }

    private func colorForSwiftToken(_ kind: SwiftTokenKind, isLight: Bool, textPrimary: SIMD4<Float>) -> SIMD4<Float> {
        switch kind {
        case .plain:
            return textPrimary
        case .keyword:
            return isLight ? SIMD4(0.68, 0.08, 0.44, 1) : SIMD4(0.99, 0.44, 0.68, 1)
        case .type:
            return isLight ? SIMD4(0.11, 0.42, 0.56, 1) : SIMD4(0.46, 0.85, 0.98, 1)
        case .string:
            return isLight ? SIMD4(0.76, 0.14, 0.12, 1) : SIMD4(0.99, 0.54, 0.44, 1)
        case .number:
            return isLight ? SIMD4(0.14, 0.28, 0.78, 1) : SIMD4(0.82, 0.76, 0.42, 1)
        case .comment:
            return isLight ? SIMD4(0.38, 0.44, 0.48, 1) : SIMD4(0.50, 0.56, 0.62, 1)
        }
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
        let isLight = ctx.palette.isLight

        // High-contrast semantic status colors (crisp in both Dark Aqua and Light Aqua)
        let goodCol = isLight ? SIMD4<Float>(0.05, 0.48, 0.22, 1) : ctx.palette.good
        let warnCol = isLight ? SIMD4<Float>(0.72, 0.42, 0.02, 1) : ctx.palette.warn

        // 1. Compact live-stream HUD & control bar (34pt)
        let hudR = CGRect(x: area.minX, y: area.minY, width: area.width, height: 34)
        let hudFill = isLight ? SIMD4<Float>(0, 0, 0, 0.035) : SIMD4<Float>(1, 1, 1, 0.04)
        ctx.addRect(hudR, radiusPt: 8, fill: hudFill, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: area, layer: .glassChrome)

        // Pre-measure right-aligned live stream telemetry so left buttons NEVER collide with it at any window width
        let activeTools = entries.filter {
            if case .toolCall(_, _, _, let startAt, _) = $0.kind {
                return elapsedSec >= startAt && $0.toolStatus == .running
            }
            return false
        }.count
        let statsStr = String(
            format: "%d tok · %d running · Drift %.1f pt",
            totalStreamedTokens,
            activeTools,
            maxAnchorDriftPt
        )
        let stW = CGFloat(ctx.atlas.measureWidth(text: statsStr, role: .mono, sizePt: 10.5))

        var bx = hudR.minX + 8
        let btnY = hudR.minY + 5
        let btnH: CGFloat = 24
        drawRecipeButton(
            ctx: ctx,
            id: "stream_toggle_play",
            rect: CGRect(x: bx, y: btnY, width: 72, height: btnH),
            label: isPlaying ? "Pause" : "Play",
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

        drawRecipeButton(
            ctx: ctx,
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
            drawRecipeButton(
                ctx: ctx,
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

        // Clean live HUD stats on right (removed confusing "Expand/Collapse Tool Above" button — click any tool card directly!)
        ctx.drawText(
            statsStr,
            xPt: Float(hudR.maxX - stW - 10),
            yPt: Float(hudR.midY - 6.0),
            role: .mono,
            sizePt: 10.5,
            color: maxAnchorDriftPt < 0.5 ? goodCol : warnCol,
            clipPt: hudR,
            layer: .glassChrome
        )

        // 2. Scrollable Transcript Viewport
        let vp = CGRect(x: area.minX, y: hudR.maxY + 8, width: area.width, height: max(120, area.maxY - hudR.maxY - 12))
        lastViewportClip = vp
        let colW = Float(min(860.0, vp.width - 28))
        let colX = vp.minX + floor((vp.width - 14 - CGFloat(colW)) * 0.5)

        if abs(lastLayoutWidth - colW) > 0.5 || abs(lastViewportH - Float(vp.height)) > 0.5 || entryTopY.count != entries.count {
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
        let cardSurface = isLight ? SIMD4<Float>(1, 1, 1, 0.96) : SIMD4<Float>(0.13, 0.135, 0.15, 0.96)
        let codeBg = isLight ? SIMD4<Float>(0.945, 0.953, 0.972, 1) : SIMD4<Float>(0.08, 0.085, 0.10, 1)
        let inlineCodeBg = isLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.065) : SIMD4<Float>(1.0, 1.0, 1.0, 0.09)
        let inlineCodeTxt = isLight ? SIMD4<Float>(0.10, 0.32, 0.66, 1) : SIMD4<Float>(0.58, 0.84, 1.0, 1)

        for i in entries.indices {
            let e = entries[i]
            let drawH = (e.animatedHeight >= 0) ? e.animatedHeight : e.measuredHeight
            guard drawH > 1 else { continue }
            let screenY = vp.minY + CGFloat(entryTopY[i] - scrollOff)
            let cardR = CGRect(x: colX, y: screenY, width: CGFloat(colW), height: CGFloat(drawH))
            if cardR.maxY < vp.minY - 24 || cardR.minY > vp.maxY + 24 { continue }

            let cardAlpha = max(0.05, min(1.0, e.revealAlpha))
            let cardClip = cardR.intersection(vp)
            guard !cardClip.isNull, !cardClip.isEmpty else { continue }
            switch e.kind {
            case .userPrompt(let text, _):
                let userBg = isLight ? SIMD4<Float>(0.0, 0.44, 0.95, 0.09) : SIMD4<Float>(0.10, 0.48, 0.98, 0.14)
                let userBord = isLight ? SIMD4<Float>(0.0, 0.44, 0.95, 0.24) : SIMD4<Float>(0.24, 0.62, 1.0, 0.28)
                ctx.addRect(cardR, radiusPt: 10, fill: userBg, border: userBord, borderWidthPt: 0.75, opacity: cardAlpha, clipPt: vp, layer: .baseChrome)
                ctx.drawText("USER PROMPT", xPt: Float(cardR.minX + 14), yPt: Float(cardR.minY + 10), role: .semibold, sizePt: 9.5, color: ctx.palette.accent, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                let lines = wrapLines(text, widthPt: colW - 28, role: .medium, sizePt: 13.0, atlas: ctx.atlas)
                var ly = cardR.minY + 28
                for (li, line) in lines.enumerated() {
                    textSelection.register(SelectableLine(blockID: e.id, blockIndex: i, lineOrdinal: li, text: line, rectPt: CGRect(x: cardR.minX + 14, y: ly, width: cardR.width - 28, height: 19.5), role: .medium, sizePt: 13.0))
                    ctx.drawText(line, xPt: Float(cardR.minX + 14), yPt: Float(ly), role: .medium, sizePt: 13.0, color: ctx.palette.textPrimary, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                    ly += 19.5
                }
                ctx.registerHit(HitRegion(id: e.id, rectPt: cardR, clipRectPt: vp, zOrder: 12, role: .row, label: "User prompt", value: text, groupID: "stream_transcript_scroll", isInteractive: false))

            case .toolCall(let name, let detail, let outLines, _, _):
                let isDone = (e.toolStatus == .done)
                let dotCol = isDone ? goodCol : warnCol
                ctx.addRect(cardR, radiusPt: 9, fill: cardSurface, border: ctx.palette.border, borderWidthPt: 0.65, opacity: cardAlpha, clipPt: vp, layer: .baseChrome)
                let headerR = CGRect(x: cardR.minX, y: cardR.minY, width: cardR.width, height: 42)
                ctx.addRect(CGRect(x: headerR.minX + 14, y: headerR.midY - 3.5, width: 7, height: 7), radiusPt: 3.5, fill: dotCol, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                ctx.drawText(name, xPt: Float(headerR.minX + 28), yPt: Float(headerR.midY - 7.5), role: .monoMedium, sizePt: 12.0, color: ctx.palette.textPrimary, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                let nameW = Float(ctx.atlas.measureWidth(text: name, role: .monoMedium, sizePt: 12.0))
                ctx.drawText(detail, xPt: Float(headerR.minX + 38) + nameW, yPt: Float(headerR.midY - 7.0), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, opacity: cardAlpha, maxWidthPt: max(40, headerR.width - CGFloat(nameW) - 130), clipPt: cardClip, layer: .baseChrome)
                let badgeStr = isDone ? (e.isExpanded ? "Done ▾" : "Done ▸") : "Running…"
                let bw = Float(ctx.atlas.measureWidth(text: badgeStr, role: .medium, sizePt: 10.5))
                ctx.drawText(badgeStr, xPt: Float(headerR.maxX) - bw - 14, yPt: Float(headerR.midY - 6.5), role: .medium, sizePt: 10.5, color: dotCol, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                ctx.registerHit(HitRegion(id: "stream_tool_toggle_\(e.id)", rectPt: headerR, clipRectPt: vp, zOrder: 18, role: .button, label: "Tool \(name) \(isDone ? "done" : "running")", value: e.isExpanded ? "expanded" : "collapsed", groupID: "stream_transcript_scroll"))

                if drawH > 46 {
                    let bodyH = max(0, cardR.height - 50)
                    let bodyR = CGRect(x: cardR.minX + 10, y: headerR.maxY + 2, width: cardR.width - 20, height: bodyH)
                    let bodyClip = bodyR.intersection(cardClip)
                    if !bodyClip.isNull, !bodyClip.isEmpty {
                        let expandAlpha = min(1.0, max(0.0, (drawH - 44.0) / 24.0)) * cardAlpha
                        ctx.addRect(bodyR, radiusPt: 6, fill: codeBg, border: ctx.palette.border, borderWidthPt: 0.5, opacity: expandAlpha, clipPt: cardClip, layer: .baseChrome)
                        var oy = bodyR.minY + 6
                        for (oi, ol) in outLines.enumerated() {
                            textSelection.register(SelectableLine(blockID: e.id, blockIndex: i, lineOrdinal: oi, text: ol, rectPt: CGRect(x: bodyR.minX + 10, y: oy, width: bodyR.width - 20, height: 17.0), role: .mono, sizePt: 11.0))
                            ctx.drawText(ol, xPt: Float(bodyR.minX + 10), yPt: Float(oy), role: .mono, sizePt: 11.0, color: ctx.palette.textSecondary, opacity: expandAlpha, maxWidthPt: bodyR.width - 20, clipPt: bodyClip, layer: .baseChrome)
                            oy += 17.0
                        }
                    }
                }

            case .assistantMarkdown:
                let full = effectiveAssistantText(for: e)
                let vis = String(full.prefix(min(e.revealedChars, full.count)))
                let isStreamingHere = e.revealedChars < full.count && isPlaying
                ctx.addRect(cardR, radiusPt: 10, fill: cardSurface, border: ctx.palette.border, borderWidthPt: 0.6, clipPt: vp, layer: .baseChrome)
                ctx.drawText(isStreamingHere ? "AGENT · STREAMING" : "AGENT", xPt: Float(cardR.minX + 14), yPt: Float(cardR.minY + 9), role: .semibold, sizePt: 9.5, color: isStreamingHere ? ctx.palette.accent : ctx.palette.textMuted, clipPt: cardClip, layer: .baseChrome)

                var ly = cardR.minY + 26
                var lineOrd = 0
                var lastCursorX: CGFloat = cardR.minX + 14
                var lastCursorY: CGFloat = ly
                let segs = splitMarkdownSegmentsIncremental(entryID: e.id, text: vis)
                for seg in segs {
                    if seg.isCode {
                        let cLines = seg.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                        let boxH = CGFloat(Self.codeBoxVerticalPadding + Float(max(1, cLines.count)) * Self.codeLineHeight)
                        let cRect = CGRect(x: cardR.minX + 12, y: ly, width: cardR.width - 24, height: boxH)
                        ctx.addRect(cRect, radiusPt: 7, fill: codeBg, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: cardClip, layer: .baseChrome)
                        var cy = cRect.minY + 8
                        for cl in cLines {
                            textSelection.register(SelectableLine(blockID: e.id, blockIndex: i, lineOrdinal: lineOrd, text: cl, rectPt: CGRect(x: cRect.minX + 10, y: cy, width: cRect.width - 20, height: CGFloat(Self.codeLineHeight)), role: .mono, sizePt: 11.5))
                            var cx = Float(cRect.minX + 10)
                            let maxX = Float(cRect.maxX - 10)
                            for tok in tokenizeSwiftLine(cl) {
                                let rem = maxX - cx
                                if rem <= 2 { break }
                                let col = colorForSwiftToken(tok.kind, isLight: isLight, textPrimary: ctx.palette.textPrimary)
                                ctx.drawText(tok.text, xPt: cx, yPt: Float(cy), role: .mono, sizePt: 11.5, color: col, maxWidthPt: CGFloat(rem), clipPt: cardClip, layer: .baseChrome)
                                cx += Float(ctx.atlas.measureWidth(text: tok.text, role: .mono, sizePt: 11.5))
                            }
                            lastCursorX = CGFloat(min(cx + 2, maxX))
                            lastCursorY = cy + 1
                            lineOrd += 1
                            cy += CGFloat(Self.codeLineHeight)
                        }
                        ly = cRect.maxY + CGFloat(Self.codeBoxBottomGap)
                    } else {
                        let styledLines = layoutProseLines(seg.text, widthPt: colW - 28, atlas: ctx.atlas)
                        for line in styledLines {
                            textSelection.register(SelectableLine(blockID: e.id, blockIndex: i, lineOrdinal: lineOrd, text: line.plainText, rectPt: CGRect(x: cardR.minX + 14, y: ly, width: cardR.width - 28, height: 19.5), role: .regular, sizePt: 13.0))
                            var sx = Float(cardR.minX + 14)
                            for sp in line.spans {
                                let (role, sz) = fontRole(for: sp.style)
                                let tw = Float(ctx.atlas.measureWidth(text: sp.text, role: role, sizePt: sz))
                                if sp.style == .code {
                                    let chipR = CGRect(x: CGFloat(sx + 1), y: ly + 1.5, width: CGFloat(tw + 6), height: 16.0)
                                    ctx.addRect(chipR, radiusPt: 4, fill: inlineCodeBg, clipPt: cardClip, layer: .baseChrome)
                                    ctx.drawText(sp.text, xPt: sx + 4, yPt: Float(ly + 1.5), role: role, sizePt: sz, color: inlineCodeTxt, clipPt: cardClip, layer: .baseChrome)
                                    sx += tw + 8
                                } else {
                                    ctx.drawText(sp.text, xPt: sx, yPt: Float(ly), role: role, sizePt: sz, color: ctx.palette.textPrimary, clipPt: cardClip, layer: .baseChrome)
                                    sx += tw
                                }
                            }
                            lastCursorX = CGFloat(sx + 2)
                            lastCursorY = ly + 2
                            lineOrd += 1
                            ly += 19.5
                        }
                        ly += 8
                    }
                }

                // Live pulsing accent cursor at the streaming tail while tokens are arriving
                if isStreamingHere {
                    let pulse = Float(0.45 + 0.55 * (0.5 + 0.5 * sin(elapsedSec * 9.0)))
                    let curCol = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, pulse)
                    ctx.addRect(CGRect(x: lastCursorX, y: lastCursorY, width: 2.5, height: 14.5), radiusPt: 1.25, fill: curCol, clipPt: cardClip, layer: .baseChrome)
                }

                ctx.registerHit(HitRegion(id: e.id, rectPt: cardR, clipRectPt: vp, zOrder: 12, role: .row, label: "Agent response", value: String(stripInlineMarkdown(vis).prefix(80)), groupID: "stream_transcript_scroll", isInteractive: false))

            case .codeDiff(let file, let lines, _):
                ctx.addRect(cardR, radiusPt: 10, fill: codeBg, border: ctx.palette.border, borderWidthPt: 0.75, clipPt: vp, layer: .baseChrome)
                let headR = CGRect(x: cardR.minX, y: cardR.minY, width: cardR.width, height: 34)
                ctx.drawText("DIFF · \(file)", xPt: Float(headR.minX + 14), yPt: Float(headR.midY - 6.5), role: .monoMedium, sizePt: 11.0, color: ctx.palette.textPrimary, maxWidthPt: max(80, headR.width - 210), clipPt: cardClip, layer: .baseChrome)

                let accSel = (e.diffDecision == .accepted)
                let rejSel = (e.diffDecision == .rejected)
                let accID = (e.id == "stream_diff_1") ? "stream_diff_accept" : "stream_diff_accept_\(e.id)"
                let rejID = (e.id == "stream_diff_1") ? "stream_diff_reject" : "stream_diff_reject_\(e.id)"
                drawRecipeButton(
                    ctx: ctx,
                    id: accID,
                    rect: CGRect(x: headR.maxX - 172, y: headR.minY + 5, width: 92, height: 24),
                    label: accSel ? "Accepted" : "Accept",
                    symbol: accSel ? "checkmark" : nil,
                    style: accSel ? .accent : .subtle,
                    isSelected: accSel,
                    isHovered: hoveredID == accID,
                    fontSizePt: 10.5,
                    radiusPt: 6,
                    clipPt: cardClip,
                    layer: .cardOverlays,
                    zOrder: 30
                )
                drawRecipeButton(
                    ctx: ctx,
                    id: rejID,
                    rect: CGRect(x: headR.maxX - 74, y: headR.minY + 5, width: 66, height: 24),
                    label: rejSel ? "Rejected" : "Reject",
                    style: rejSel ? .accent : .subtle,
                    isSelected: rejSel,
                    isHovered: hoveredID == rejID,
                    fontSizePt: 10.5,
                    radiusPt: 6,
                    clipPt: cardClip,
                    layer: .cardOverlays,
                    zOrder: 30
                )
                ctx.addRect(CGRect(x: cardR.minX + 1, y: headR.maxY, width: cardR.width - 2, height: 0.5), fill: ctx.palette.border, clipPt: cardClip, layer: .baseChrome)

                var dy = headR.maxY + 6
                for (di, line) in lines.prefix(e.revealedChars).enumerated() {
                    let lr = CGRect(x: cardR.minX + 6, y: dy - 1, width: cardR.width - 12, height: 17)
                    let txtCol: SIMD4<Float>
                    if line.hasPrefix("+") {
                        ctx.addRect(lr, radiusPt: 3, fill: SIMD4(0.14, 0.72, 0.36, isLight ? 0.16 : 0.20), clipPt: cardClip, layer: .baseChrome)
                        txtCol = isLight ? SIMD4(0.06, 0.44, 0.18, 1) : SIMD4(0.44, 0.94, 0.58, 1)
                    } else if line.hasPrefix("-") {
                        ctx.addRect(lr, radiusPt: 3, fill: SIMD4(0.92, 0.24, 0.24, isLight ? 0.14 : 0.20), clipPt: cardClip, layer: .baseChrome)
                        txtCol = isLight ? SIMD4(0.68, 0.12, 0.12, 1) : SIMD4(1.0, 0.52, 0.50, 1)
                    } else if line.hasPrefix("@@") {
                        txtCol = ctx.palette.accent
                    } else {
                        txtCol = ctx.palette.textSecondary
                    }
                    textSelection.register(SelectableLine(blockID: e.id, blockIndex: i, lineOrdinal: di, text: line, rectPt: CGRect(x: lr.minX + 8, y: dy, width: lr.width - 14, height: 17.0), role: .mono, sizePt: 11.0))
                    ctx.drawText(line, xPt: Float(lr.minX + 8), yPt: Float(dy), role: .mono, sizePt: 11.0, color: txtCol, maxWidthPt: lr.width - 14, clipPt: cardClip, layer: .baseChrome)
                    dy += 17.0
                }
            }
        }

        // Draw active text selection highlight rects cleanly over the streaming transcript
        if textSelection.hasSelection {
            let selStyle = ctx.textSelectionStyle(isOverlay: true)
            for sr in textSelection.selectionRects(atlas: ctx.atlas) {
                ctx.addRect(sr, radiusPt: selStyle.radiusPt, fill: selStyle.fill, clipPt: vp, layer: .cardOverlays, bypassStyleTransform: true)
            }
        }

        // Native-style vertical scrollbar track & proportional thumb along right viewport edge
        if scroll.maxOffset > 1 {
            let trackR = CGRect(x: vp.maxX - 9, y: vp.minY + 4, width: 6, height: max(32, vp.height - 8))
            let ratio = max(0.08, min(1.0, CGFloat(vp.height) / CGFloat(max(1, totalContentH))))
            let thumbH = max(28, trackR.height * ratio)
            let frac = CGFloat(max(0, min(1, scroll.offset / max(1, scroll.maxOffset))))
            let thumbY = trackR.minY + (trackR.height - thumbH) * frac
            let thumbR = CGRect(x: trackR.minX, y: thumbY, width: trackR.width, height: thumbH)
            lastScrollbarTrack = trackR
            lastScrollbarThumb = thumbR

            let thumbAlpha: Float = isDraggingScrollbar ? 0.62 : (hoveredID == "stream_scrollbar" ? 0.48 : 0.30)
            let thumbCol = isLight ? SIMD4<Float>(0, 0, 0, thumbAlpha) : SIMD4<Float>(1, 1, 1, thumbAlpha)
            ctx.addRect(thumbR, radiusPt: 3, fill: thumbCol, clipPt: vp, layer: .cardOverlays)
            ctx.registerHit(HitRegion(id: "stream_scrollbar", rectPt: trackR.insetBy(dx: -4, dy: 0), clipRectPt: vp, zOrder: 40, role: .slider, label: "Transcript scrollbar"))
        } else {
            lastScrollbarTrack = .zero
            lastScrollbarThumb = .zero
        }

        // Floating Liquid Glass "Jump to Live Stream ↓" pill whenever the user is scrolled up reading earlier messages
        lastJumpToLiveRect = .zero
        if !isAutoFollow && scroll.maxOffset > 20 {
            let pillW: CGFloat = 158
            let pillR = CGRect(x: vp.midX - pillW * 0.5, y: vp.maxY - 38, width: pillW, height: 28)
            lastJumpToLiveRect = pillR
            ctx.addSoftShadow(pillR, radiusPt: 14, sigmaPt: 10, offsetYPt: 4, color: SIMD4(0, 0, 0, 0.28), clipPt: vp, layer: .glassChrome)
            ctx.addLiquidGlass(pillR, radiusPt: 14, clipPt: vp, layer: .glassChrome)
            let lbl = "Jump to live stream"
            let lw = Float(ctx.atlas.measureWidth(text: lbl, role: .semibold, sizePt: 11.5))
            let vib = GlyphVibrancy.glassPrimary(isLightMode: isLight)
            ctx.drawText(lbl, xPt: Float(pillR.midX) - lw * 0.5 - 6, yPt: Float(pillR.midY - 6.8), role: .semibold, sizePt: 11.5, color: vib.color, clipPt: vp, layer: .glassChrome, vibrancy: vib.vibrancy)
            ctx.drawSymbol("arrow.down", centerXPt: Float(pillR.midX) + lw * 0.5 + 4, centerYPt: Float(pillR.midY), pointSize: 10, role: .bold, color: vib.color, clipPt: vp, layer: .glassChrome, vibrancy: vib.vibrancy)
            ctx.registerHit(HitRegion(id: "stream_jump_live", rectPt: pillR, clipRectPt: vp, zOrder: 80, role: .button, label: "Jump to live stream"))
        }
    }

    // MARK: - Mobile 6-Era Touch-Native Scene Builder (iOS Portrait & Landscape)

    public typealias MobileButtonDrawer = (
        _ ctx: RenderContext,
        _ id: String,
        _ rect: CGRect,
        _ label: String,
        _ symbol: String?,
        _ isActive: Bool,
        _ isHovered: Bool,
        _ fontSizePt: CGFloat,
        _ radiusPt: Float,
        _ clipPt: CGRect?,
        _ layer: RenderLayer,
        _ zOrder: Int
    ) -> Void

    /// Generic visual theme for compact mobile transcript rendering (defaults to modern Light/Dark).
    public struct MobileTheme: Sendable {
        public var cardIsLight: Bool
        public var isMonochrome: Bool
        public var useContinuousCorners: Bool
        public var hardShadow: Bool
        public var whiteBevelShadow: Bool
        public var cardFill: SIMD4<Float>
        public var cardBorder: SIMD4<Float>
        public var cardRadius: Float
        public var cardBorderW: Float

        public init(
            cardIsLight: Bool,
            isMonochrome: Bool = false,
            useContinuousCorners: Bool = true,
            hardShadow: Bool = false,
            whiteBevelShadow: Bool = false,
            cardFill: SIMD4<Float>,
            cardBorder: SIMD4<Float>,
            cardRadius: Float = 14,
            cardBorderW: Float = 0.75
        ) {
            self.cardIsLight = cardIsLight
            self.isMonochrome = isMonochrome
            self.useContinuousCorners = useContinuousCorners
            self.hardShadow = hardShadow
            self.whiteBevelShadow = whiteBevelShadow
            self.cardFill = cardFill
            self.cardBorder = cardBorder
            self.cardRadius = cardRadius
            self.cardBorderW = cardBorderW
        }

        public static func modern(isLightMode: Bool) -> MobileTheme {
            MobileTheme(
                cardIsLight: isLightMode,
                cardFill: isLightMode ? SIMD4(1, 1, 1, 0.97) : SIMD4(0.145, 0.150, 0.165, 0.98),
                cardBorder: isLightMode ? SIMD4(0, 0, 0, 0.09) : SIMD4(1, 1, 1, 0.10),
                cardRadius: 14,
                cardBorderW: 0.75
            )
        }
    }

    private func mobileSwiftTokenStyle(_ kind: SwiftTokenKind, isMonochrome: Bool, isCardLight: Bool, primaryInk: SIMD4<Float>) -> (color: SIMD4<Float>, role: FontRole) {
        if isMonochrome {
            return (SIMD4(0, 0, 0, 1), kind == .keyword ? .monoMedium : .mono)
        }
        switch kind {
        case .plain:
            return (primaryInk, .mono)
        case .keyword:
            return (isCardLight ? SIMD4(0.62, 0.05, 0.38, 1) : SIMD4(1.00, 0.48, 0.72, 1), .monoMedium)
        case .type:
            return (isCardLight ? SIMD4(0.05, 0.35, 0.49, 1) : SIMD4(0.48, 0.86, 1.00, 1), .mono)
        case .string:
            return (isCardLight ? SIMD4(0.68, 0.09, 0.08, 1) : SIMD4(1.00, 0.58, 0.48, 1), .mono)
        case .number:
            return (isCardLight ? SIMD4(0.09, 0.22, 0.70, 1) : SIMD4(0.88, 0.82, 0.46, 1), .mono)
        case .comment:
            return (isCardLight ? SIMD4(0.28, 0.34, 0.40, 1) : SIMD4(0.62, 0.68, 0.74, 1), .mono)
        }
    }

    public func buildCompactMobileScene(
        ctx: RenderContext,
        viewport vp: CGRect,
        theme: MobileTheme? = nil,
        pressedID: String?,
        drawButton: MobileButtonDrawer? = nil
    ) {
        isCompactMobile = true
        lastAtlas = ctx.atlas
        textSelection.beginFrame()
        lastViewportClip = vp

        let th = theme ?? .modern(isLightMode: ctx.isLightMode)
        let isMono = th.isMonochrome
        let cardFill = th.cardFill
        let cardBorder = th.cardBorder
        let cardRadius = th.cardRadius
        let cardBorderW = th.cardBorderW
        let cardIsLight = th.cardIsLight

        let padX: CGFloat = 14
        let colW = Float(max(220, vp.width - padX * 2))
        let colX = vp.minX + padX

        if abs(lastLayoutWidth - colW) > 0.5 || abs(lastViewportH - Float(vp.height)) > 0.5 || entryTopY.count != entries.count {
            recomputeLayoutAndPreserveAnchor(widthPt: colW, atlas: ctx.atlas)
        }

        let primaryInk: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.06, 0.07, 0.10, 0.98) : SIMD4(0.95, 0.96, 0.99, 0.98))
        let secondaryInk: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 0.90)
            : (cardIsLight ? SIMD4(0.24, 0.27, 0.34, 0.96) : SIMD4(0.76, 0.80, 0.88, 0.96))
        let accentInk: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.0, 0.34, 0.78, 1.0) : SIMD4(0.36, 0.76, 1.0, 1.0))
        let goodCol: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.04, 0.44, 0.18, 1.0) : SIMD4(0.34, 0.92, 0.54, 1.0))
        let warnCol: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.64, 0.34, 0.0, 1.0) : SIMD4(1.0, 0.76, 0.26, 1.0))

        let codeBg: SIMD4<Float> = isMono
            ? SIMD4(1, 1, 1, 1)
            : (cardIsLight ? SIMD4(0.945, 0.953, 0.972, 1.0) : SIMD4(0.075, 0.082, 0.098, 1.0))
        let codeBord: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.76, 0.79, 0.85, 1.0) : SIMD4(1, 1, 1, 0.11))
        let inlineCodeBg: SIMD4<Float> = isMono
            ? SIMD4(0.92, 0.92, 0.92, 1.0)
            : (cardIsLight ? SIMD4(0.0, 0.0, 0.0, 0.065) : SIMD4(1.0, 1.0, 1.0, 0.11))
        let inlineCodeTxt: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.06, 0.28, 0.62, 1.0) : SIMD4(0.60, 0.86, 1.0, 1.0))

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

        for i in entries.indices {
            let e = entries[i]
            let drawH = (e.animatedHeight >= 0) ? e.animatedHeight : e.measuredHeight
            guard drawH > 1 else { continue }
            let screenY = vp.minY + CGFloat(entryTopY[i] - scrollOff)
            let cardR = CGRect(x: colX, y: screenY, width: CGFloat(colW), height: CGFloat(drawH))
            if cardR.maxY < vp.minY - 24 || cardR.minY > vp.maxY + 24 { continue }

            let cardAlpha = max(0.05, min(1.0, e.revealAlpha))
            let cardClip = cardR.intersection(vp)
            guard !cardClip.isNull, !cardClip.isEmpty else { continue }

            let drawCardShell: (SIMD4<Float>, SIMD4<Float>) -> Void = { fill, bord in
                if th.whiteBevelShadow {
                    ctx.addRect(cardR.offsetBy(dx: 0, dy: 1.0), radiusPt: cardRadius, fill: SIMD4(1, 1, 1, 0.65), opacity: cardAlpha, clipPt: vp, layer: .baseChrome, bypassStyleTransform: true)
                }
                if th.hardShadow {
                    ctx.addRect(cardR.offsetBy(dx: 2.0, dy: 2.0), radiusPt: 0, fill: SIMD4(0, 0, 0, 0.88), opacity: cardAlpha, clipPt: vp, layer: .baseChrome, bypassStyleTransform: true)
                }
                ctx.addRect(cardR, radiusPt: cardRadius, fill: fill, border: bord, borderWidthPt: cardBorderW, opacity: cardAlpha, continuous: th.useContinuousCorners, clipPt: vp, layer: .baseChrome, bypassStyleTransform: true)
            }

            switch e.kind {
            case .userPrompt(let text, _):
                let userFill: SIMD4<Float>
                let userBord: SIMD4<Float>
                if isMono {
                    userFill = SIMD4(1, 1, 1, 1)
                    userBord = SIMD4(0, 0, 0, 1)
                } else if cardIsLight {
                    userFill = SIMD4(0.925, 0.958, 1.0, 1.0)
                    userBord = SIMD4(0.0, 0.40, 0.88, 0.32)
                } else {
                    userFill = SIMD4(0.09, 0.16, 0.27, 0.98)
                    userBord = SIMD4(0.26, 0.62, 1.0, 0.34)
                }
                drawCardShell(userFill, userBord)
                if isMono {
                    ctx.addRect(CGRect(x: cardR.minX, y: cardR.minY, width: cardR.width, height: 22), radiusPt: 0, fill: SIMD4(0, 0, 0, 1), opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                    ctx.drawText("USER PROMPT", xPt: Float(cardR.minX + 12), yPt: Float(cardR.minY + 6), role: .bold, sizePt: 9.5, color: SIMD4(1, 1, 1, 1), opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                } else {
                    ctx.drawText("USER PROMPT", xPt: Float(cardR.minX + 12), yPt: Float(cardR.minY + 9), role: .semibold, sizePt: 9.5, color: accentInk, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                }
                let lines = wrapLines(text, widthPt: colW - 24, role: .medium, sizePt: 13.0, atlas: ctx.atlas)
                var ly = cardR.minY + 28
                for line in lines {
                    ctx.drawText(line, xPt: Float(cardR.minX + 12), yPt: Float(ly), role: .medium, sizePt: 13.0, color: primaryInk, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                    ly += 19.5
                }
                ctx.registerHit(HitRegion(id: e.id, rectPt: cardR, clipRectPt: vp, zOrder: 12, role: .row, label: "User prompt", value: text, groupID: "stream_transcript_scroll", isInteractive: false))

            case .toolCall(let name, let detail, let outLines, _, _):
                let isDone = (e.toolStatus == .done)
                let dotCol = isDone ? goodCol : warnCol
                drawCardShell(cardFill, cardBorder)
                let headerR = CGRect(x: cardR.minX, y: cardR.minY, width: cardR.width, height: 44)
                ctx.addRect(CGRect(x: headerR.minX + 12, y: headerR.midY - 3.5, width: 7, height: 7), radiusPt: isMono ? 0 : 3.5, fill: dotCol, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                ctx.drawText(name, xPt: Float(headerR.minX + 25), yPt: Float(headerR.midY - 7.5), role: .monoMedium, sizePt: 11.5, color: primaryInk, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                let nameW = Float(ctx.atlas.measureWidth(text: name, role: .monoMedium, sizePt: 11.5))
                let badgeStr = isDone ? (e.isExpanded ? "Done ▾" : "Done ▸") : "Running…"
                let bw = Float(ctx.atlas.measureWidth(text: badgeStr, role: .semibold, sizePt: 10.5))
                let detailX = Float(headerR.minX + 33) + nameW
                let detailMaxW = max(24, Float(headerR.maxX) - bw - 22 - detailX)
                if detailMaxW >= 28 {
                    ctx.drawText(detail, xPt: detailX, yPt: Float(headerR.midY - 7.0), role: .regular, sizePt: 11.0, color: secondaryInk, opacity: cardAlpha, maxWidthPt: CGFloat(detailMaxW), clipPt: cardClip, layer: .baseChrome)
                }
                ctx.drawText(badgeStr, xPt: Float(headerR.maxX) - bw - 12, yPt: Float(headerR.midY - 6.5), role: .semibold, sizePt: 10.5, color: dotCol, opacity: cardAlpha, clipPt: cardClip, layer: .baseChrome)
                ctx.registerHit(HitRegion(id: "stream_tool_toggle_\(e.id)", rectPt: headerR, clipRectPt: vp, zOrder: 18, role: .button, label: "Tool \(name) \(isDone ? "done" : "running")", value: e.isExpanded ? "expanded" : "collapsed", groupID: "stream_transcript_scroll"))

                if drawH > 48 {
                    let bodyH = max(0, cardR.height - 52)
                    let bodyR = CGRect(x: cardR.minX + 10, y: headerR.maxY + 2, width: cardR.width - 20, height: bodyH)
                    let bodyClip = bodyR.intersection(cardClip)
                    if !bodyClip.isNull, !bodyClip.isEmpty {
                        let expandAlpha = min(1.0, max(0.0, (drawH - 46.0) / 24.0)) * cardAlpha
                        ctx.addRect(bodyR, radiusPt: isMono ? 0 : 6, fill: codeBg, border: codeBord, borderWidthPt: isMono ? 1.0 : 0.5, opacity: expandAlpha, clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                        var oy = bodyR.minY + 6
                        let toolWrapW = Float(max(120, bodyR.width - 16))
                        for ol in outLines {
                            for wl in wrapMonoLine(ol, maxWidthPt: toolWrapW, sizePt: 10.0, atlas: ctx.atlas) {
                                ctx.drawText(wl, xPt: Float(bodyR.minX + 8), yPt: Float(oy), role: .mono, sizePt: 10.0, color: secondaryInk, opacity: expandAlpha, maxWidthPt: bodyR.width - 14, clipPt: bodyClip, layer: .baseChrome)
                                oy += 15.5
                            }
                        }
                    }
                }

            case .assistantMarkdown:
                let full = effectiveAssistantText(for: e)
                let vis = String(full.prefix(min(e.revealedChars, full.count)))
                let isStreamingHere = e.revealedChars < full.count && isPlaying
                drawCardShell(cardFill, cardBorder)
                ctx.drawText(isStreamingHere ? "AGENT · STREAMING" : "AGENT", xPt: Float(cardR.minX + 12), yPt: Float(cardR.minY + 9), role: .semibold, sizePt: 9.5, color: isStreamingHere ? accentInk : secondaryInk, clipPt: cardClip, layer: .baseChrome)

                var ly = cardR.minY + 26
                var lastCursorX: CGFloat = cardR.minX + 12
                var lastCursorY: CGFloat = ly
                let segs = splitMarkdownSegmentsIncremental(entryID: e.id, text: vis)
                for seg in segs {
                    if seg.isCode {
                        let rawCodeLines = seg.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                        let codeWrapW = Float(max(120, cardR.width - 36))
                        var wrappedTokenRows: [[SwiftToken]] = []
                        for cl in rawCodeLines {
                            wrappedTokenRows.append(contentsOf: wrapSwiftCodeLine(cl, maxWidthPt: codeWrapW, sizePt: 10.5, atlas: ctx.atlas))
                        }
                        let boxH = CGFloat(Self.mobileCodeBoxVerticalPadding + Float(max(1, wrappedTokenRows.count)) * Self.mobileCodeLineHeight)
                        let cRect = CGRect(x: cardR.minX + 10, y: ly, width: cardR.width - 20, height: boxH)
                        ctx.addRect(cRect, radiusPt: isMono ? 0 : 7, fill: codeBg, border: codeBord, borderWidthPt: isMono ? 1.0 : 0.6, clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                        var cy = cRect.minY + 8
                        for rowTokens in wrappedTokenRows {
                            var cx = Float(cRect.minX + 8)
                            let maxX = Float(cRect.maxX - 8)
                            for tok in rowTokens {
                                let rem = maxX - cx
                                if rem <= 2 { break }
                                let st = mobileSwiftTokenStyle(tok.kind, isMonochrome: isMono, isCardLight: cardIsLight, primaryInk: primaryInk)
                                ctx.drawText(tok.text, xPt: cx, yPt: Float(cy), role: st.role, sizePt: 10.5, color: st.color, maxWidthPt: CGFloat(rem), clipPt: cardClip, layer: .baseChrome)
                                cx += Float(ctx.atlas.measureWidth(text: tok.text, role: st.role, sizePt: 10.5))
                            }
                            lastCursorX = CGFloat(min(cx + 2, maxX))
                            lastCursorY = cy + 1
                            cy += CGFloat(Self.mobileCodeLineHeight)
                        }
                        ly = cRect.maxY + CGFloat(Self.mobileCodeBoxBottomGap)
                    } else {
                        let styledLines = layoutProseLines(seg.text, widthPt: colW - 24, atlas: ctx.atlas)
                        for line in styledLines {
                            var sx = Float(cardR.minX + 12)
                            let lineMaxX = Float(cardR.maxX - 12)
                            for sp in line.spans {
                                let (role, sz) = fontRole(for: sp.style)
                                let tw = Float(ctx.atlas.measureWidth(text: sp.text, role: role, sizePt: sz))
                                let rem = max(8, lineMaxX - sx)
                                if sp.style == .code {
                                    let chipW = min(CGFloat(tw + 6), CGFloat(rem))
                                    let chipR = CGRect(x: CGFloat(sx + 1), y: ly + 1.5, width: chipW, height: 16.0)
                                    ctx.addRect(chipR, radiusPt: isMono ? 0 : 4, fill: inlineCodeBg, border: isMono ? SIMD4(0, 0, 0, 1) : .zero, borderWidthPt: isMono ? 0.8 : 0, clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                                    ctx.drawText(sp.text, xPt: sx + 4, yPt: Float(ly + 1.5), role: role, sizePt: sz, color: inlineCodeTxt, maxWidthPt: max(4, chipW - 6), clipPt: cardClip, layer: .baseChrome)
                                    sx += Float(chipW) + 2
                                } else {
                                    ctx.drawText(sp.text, xPt: sx, yPt: Float(ly), role: role, sizePt: sz, color: primaryInk, maxWidthPt: CGFloat(rem), clipPt: cardClip, layer: .baseChrome)
                                    sx += tw
                                }
                            }
                            lastCursorX = CGFloat(min(sx + 2, lineMaxX))
                            lastCursorY = ly + 2
                            ly += 19.5
                        }
                        ly += 6
                    }
                }

                if isStreamingHere {
                    let pulse = Float(0.45 + 0.55 * (0.5 + 0.5 * sin(elapsedSec * 9.0)))
                    let curCol = SIMD4<Float>(accentInk.x, accentInk.y, accentInk.z, pulse)
                    ctx.addRect(CGRect(x: lastCursorX, y: lastCursorY, width: 2.5, height: 14.5), radiusPt: isMono ? 0 : 1.25, fill: curCol, clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                }
                ctx.registerHit(HitRegion(id: e.id, rectPt: cardR, clipRectPt: vp, zOrder: 12, role: .row, label: "Agent response", value: String(stripInlineMarkdown(vis).prefix(80)), groupID: "stream_transcript_scroll", isInteractive: false))

            case .codeDiff(let file, let lines, _):
                drawCardShell(codeBg, cardBorder)
                let headR = CGRect(x: cardR.minX, y: cardR.minY, width: cardR.width, height: 42)
                let shortFile = file.split(separator: "/").last.map(String.init) ?? file
                let accSel = (e.diffDecision == .accepted)
                let rejSel = (e.diffDecision == .rejected)
                let accID = (e.id == "stream_diff_1") ? "stream_diff_accept" : "stream_diff_accept_\(e.id)"
                let rejID = (e.id == "stream_diff_1") ? "stream_diff_reject" : "stream_diff_reject_\(e.id)"
                let accW: CGFloat = accSel ? 84 : 70
                let rejW: CGFloat = rejSel ? 74 : 62
                let rejR = CGRect(x: headR.maxX - rejW - 8, y: headR.minY + 6, width: rejW, height: 30)
                let accR = CGRect(x: rejR.minX - accW - 6, y: headR.minY + 6, width: accW, height: 30)
                let titleMaxW = max(50, accR.minX - headR.minX - 18)
                ctx.drawText("DIFF · \(shortFile)", xPt: Float(headR.minX + 12), yPt: Float(headR.midY - 6.5), role: .monoMedium, sizePt: 10.5, color: primaryInk, maxWidthPt: titleMaxW, clipPt: cardClip, layer: .baseChrome)

                if let drawButton {
                    drawButton(ctx, accID, accR, accSel ? "Accepted" : "Accept", accSel ? "checkmark" : nil, accSel, pressedID == accID, 10.5, 9, cardClip, .cardOverlays, 30)
                    drawButton(ctx, rejID, rejR, rejSel ? "Rejected" : "Reject", nil, rejSel, pressedID == rejID, 10.5, 9, cardClip, .cardOverlays, 30)
                } else {
                    drawRecipeButton(ctx: ctx, id: accID, rect: accR, label: accSel ? "Accepted" : "Accept", symbol: accSel ? "checkmark" : nil, style: accSel ? .accent : .subtle, isSelected: accSel, isHovered: pressedID == accID, fontSizePt: 10.5, radiusPt: 9, clipPt: cardClip, layer: .cardOverlays, zOrder: 30)
                    drawRecipeButton(ctx: ctx, id: rejID, rect: rejR, label: rejSel ? "Rejected" : "Reject", style: rejSel ? .accent : .subtle, isSelected: rejSel, isHovered: pressedID == rejID, fontSizePt: 10.5, radiusPt: 9, clipPt: cardClip, layer: .cardOverlays, zOrder: 30)
                }
                ctx.addRect(CGRect(x: cardR.minX + 1, y: headR.maxY, width: cardR.width - 2, height: isMono ? 1.0 : 0.5), fill: codeBord, clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)

                var dy = headR.maxY + 6
                let diffWrapW = Float(max(120, cardR.width - 26))
                for line in lines.prefix(e.revealedChars) {
                    let wrapped = wrapMonoLine(line, maxWidthPt: diffWrapW, sizePt: 10.0, atlas: ctx.atlas)
                    let blockH = CGFloat(wrapped.count) * 15.5
                    let blockR = CGRect(x: cardR.minX + 6, y: dy - 1, width: cardR.width - 12, height: blockH)
                    let txtCol: SIMD4<Float>
                    if line.hasPrefix("+") {
                        if isMono {
                            ctx.addRect(blockR, radiusPt: 0, fill: SIMD4(0.90, 0.90, 0.90, 1), clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                            ctx.addRect(CGRect(x: blockR.minX, y: blockR.minY, width: 2.5, height: blockR.height), fill: SIMD4(0, 0, 0, 1), clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                            txtCol = SIMD4(0, 0, 0, 1)
                        } else {
                            ctx.addRect(blockR, radiusPt: 3, fill: SIMD4(0.12, 0.70, 0.34, cardIsLight ? 0.16 : 0.22), clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                            txtCol = cardIsLight ? SIMD4(0.04, 0.38, 0.14, 1) : SIMD4(0.52, 0.96, 0.64, 1)
                        }
                    } else if line.hasPrefix("-") {
                        if isMono {
                            ctx.addRect(blockR, radiusPt: 0, fill: SIMD4(0.82, 0.82, 0.82, 1), clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                            ctx.addRect(CGRect(x: blockR.minX, y: blockR.minY, width: 2.5, height: blockR.height), fill: SIMD4(0, 0, 0, 1), clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                            txtCol = SIMD4(0, 0, 0, 1)
                        } else {
                            ctx.addRect(blockR, radiusPt: 3, fill: SIMD4(0.90, 0.22, 0.22, cardIsLight ? 0.14 : 0.22), clipPt: cardClip, layer: .baseChrome, bypassStyleTransform: true)
                            txtCol = cardIsLight ? SIMD4(0.64, 0.08, 0.08, 1) : SIMD4(1.0, 0.60, 0.58, 1)
                        }
                    } else if line.hasPrefix("@@") {
                        txtCol = accentInk
                    } else {
                        txtCol = secondaryInk
                    }
                    for wl in wrapped {
                        ctx.drawText(wl, xPt: Float(blockR.minX + 7), yPt: Float(dy), role: .mono, sizePt: 10.0, color: txtCol, maxWidthPt: blockR.width - 12, clipPt: cardClip, layer: .baseChrome)
                        dy += 15.5
                    }
                }
            }
        }

        // Subtle iOS-style scroll indicator along right edge
        if scroll.maxOffset > 1 {
            let trackR = CGRect(x: vp.maxX - 5, y: vp.minY + 6, width: 3, height: max(24, vp.height - 12))
            let ratio = max(0.08, min(1.0, CGFloat(vp.height) / CGFloat(max(1, totalContentH))))
            let thumbH = max(24, trackR.height * ratio)
            let frac = CGFloat(max(0, min(1, scroll.offset / max(1, scroll.maxOffset))))
            let thumbR = CGRect(x: trackR.minX, y: trackR.minY + (trackR.height - thumbH) * frac, width: trackR.width, height: thumbH)
            let thumbCol = isMono
                ? SIMD4<Float>(0, 0, 0, 0.72)
                : (cardIsLight ? SIMD4<Float>(0, 0, 0, 0.28) : SIMD4<Float>(1, 1, 1, 0.30))
            ctx.addRect(thumbR, radiusPt: isMono ? 0 : 1.5, fill: thumbCol, clipPt: vp, layer: .cardOverlays, bypassStyleTransform: true)
        }

        // Floating "Jump to live stream" pill when scrolled up reading earlier turns
        lastJumpToLiveRect = .zero
        if !isAutoFollow && scroll.maxOffset > 20 {
            let pillW: CGFloat = 158
            let pillR = CGRect(x: vp.midX - pillW * 0.5, y: vp.maxY - 38, width: pillW, height: 30)
            lastJumpToLiveRect = pillR
            if let drawButton {
                drawButton(ctx, "stream_jump_live", pillR, "Jump to live", "arrow.down", true, pressedID == "stream_jump_live", 11.5, 15, vp, .glassChrome, 80)
            } else {
                drawRecipeButton(ctx: ctx, id: "stream_jump_live", rect: pillR, label: "Jump to live", symbol: "arrow.down", style: .accent, isSelected: true, isHovered: pressedID == "stream_jump_live", fontSizePt: 11.5, radiusPt: 15, clipPt: vp, layer: .glassChrome, zOrder: 80)
            }
        }
    }

    // MARK: - Self-Contained Standalone Button Helper (Zero Dependency on UIPrimitives.swift)

    private enum RecipeButtonStyle {
        case subtle
        case accent
    }

    private func drawRecipeButton(
        ctx: RenderContext,
        id: String,
        rect: CGRect,
        label: String,
        symbol: String? = nil,
        style: RecipeButtonStyle = .subtle,
        isSelected: Bool = false,
        isHovered: Bool = false,
        fontSizePt: CGFloat = 11.0,
        radiusPt: Float = 6.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 10
    ) {
        let textColor: SIMD4<Float>
        switch style {
        case .accent:
            let fill = isHovered ? ZeroKitPalette.shiftOKLabLightness(ctx.palette.accent, deltaL: 0.05) : ctx.palette.accent
            ctx.addRect(rect, radiusPt: radiusPt, fill: fill, clipPt: clipPt, layer: layer)
            textColor = SIMD4<Float>(1, 1, 1, 0.98)
        case .subtle:
            let baseFill: SIMD4<Float> = isSelected
                ? ctx.palette.accentSoft
                : (isHovered ? (ctx.palette.isLight ? SIMD4(0.06, 0.07, 0.10, 0.10) : SIMD4(1, 1, 1, 0.12)) : ctx.palette.surfaceSubtle)
            let border = isSelected ? SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.55) : ctx.palette.border
            ctx.addRect(rect, radiusPt: radiusPt, fill: baseFill, border: border, borderWidthPt: 0.75, clipPt: clipPt, layer: layer)
            textColor = isSelected ? ctx.palette.accent : ctx.palette.textPrimary
        }

        let iconW: Float = symbol != nil ? Float(fontSizePt + 3) : 0
        let iconGap: Float = (symbol != nil && !label.isEmpty) ? 5.0 : 0
        let maxTextW = CGFloat(max(8, Float(rect.width) - 16 - iconW - iconGap))
        let fitted = label.isEmpty ? "" : ctx.atlas.truncateSingleLine(text: label, role: .medium, sizePt: fontSizePt, maxWidthPt: maxTextW)
        let textW = Float(ctx.atlas.measureWidth(text: fitted, role: .medium, sizePt: fontSizePt))
        let totalW = iconW + iconGap + textW
        let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
        let midY = Float(rect.midY)

        if let sym = symbol {
            ctx.drawSymbol(sym, centerXPt: startX + iconW * 0.5, centerYPt: midY, pointSize: fontSizePt, role: .medium, color: textColor, clipPt: clipPt, layer: layer)
        }
        if !fitted.isEmpty {
            ctx.drawText(fitted, xPt: startX + iconW + iconGap, yPt: midY - Float(fontSizePt) * 0.62, role: .medium, sizePt: fontSizePt, color: textColor, clipPt: clipPt, layer: layer)
        }
        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .button,
            label: label.isEmpty ? (symbol ?? id) : label,
            value: isSelected ? "selected" : "",
            isSelected: isSelected
        ))
    }
}
