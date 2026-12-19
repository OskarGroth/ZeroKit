import AppKit
import Foundation
import Metal
import ZeroKitCore
import ZeroKitMac
import simd

/// Lab 10 — Living Text (120Hz Dynamic Silhouette Reflow) & Ghost-Click 3D X-Ray Debugger
///
/// Combines two viral demos that destroy `NSTextContainer.exclusionPaths`, Xcode View Debugger,
/// and brittle coordinate-based agent clicking:
/// - **Living Text:** Throw a live playing 420v Liquid Glass video orb straight through 2-column Retina
///   editorial prose. Pure arithmetic line-span exclusion re-breaks every line at 120Hz!
/// - **Ghost-Click & 3D X-Ray:** Peel the live UI into depth-separated 3D layers, catch an invisible
///   overlapping blocker intercepting a button click via `RenderScene.diagnoseClick(...)`, display the
///   live JSON explanation, and apply the fix in 1 click!
@MainActor
public final class LivingTextAndXRayLab {
    public enum SubMode: String, CaseIterable, Sendable {
        case livingText = "Living Text (120Hz Reflow)"
        case ghostClickXRay = "Ghost-Click 3D X-Ray"
    }

    public var subMode: SubMode = .livingText

    // Sub-mode A: Living Text (live editable & selectable text view with pure arithmetic circular-silhouette reflow at 120Hz!)
    public var autoBounce: Bool = true
    public var is3DMode: Bool = false
    public var isARMode: Bool = false
    public var mode3DSpring = Spring1D.apple(response: 0.54, dampingFraction: 0.80, initial: 0.0)
    public var modeARSpring = Spring1D.apple(response: 0.58, dampingFraction: 0.80, initial: 0.0)
    private var orbitYawSpring = Spring1D.apple(response: 0.44, dampingFraction: 0.88, initial: 0.0)
    private var orbitPitchSpring = Spring1D.apple(response: 0.44, dampingFraction: 0.88, initial: 0.0)
    private var cachedDevice: MTLDevice?
    private var arRoomTexture: MTLTexture?
    public private(set) var activeStage3D: StagePerspective3D = .flat
    public private(set) var lastProjectedOrbCenterPt: CGPoint = .zero
    public private(set) var lastProjectedOrbRadiusPt: Float = 52.0
    public var orbCenter = SIMD2<Float>(360, 260)
    public var orbVel = SIMD2<Float>(175, 115)
    public private(set) var orbRadius: Float = 52
    private var isDraggingOrb = false
    private var isDraggingTextSelection = false
    private var lastDragPagePt: CGPoint = .zero
    private var lastDragTime: CFTimeInterval = 0
    private var textStageRect: CGRect = .zero

    public func set3DMode(_ enabled: Bool, immediate: Bool = false) {
        is3DMode = enabled
        if enabled && isARMode {
            isARMode = false
            if immediate { modeARSpring.snap(to: 0.0) } else { modeARSpring.animate(to: 0.0) }
        }
        if immediate {
            mode3DSpring.snap(to: enabled ? 1.0 : 0.0)
            orbitYawSpring.snap(to: 0.0)
            orbitPitchSpring.snap(to: 0.0)
        } else {
            mode3DSpring.animate(to: enabled ? 1.0 : 0.0)
            if !enabled && !isARMode {
                orbitYawSpring.animate(to: 0.0)
                orbitPitchSpring.animate(to: 0.0)
            }
        }
    }

    public func setARMode(_ enabled: Bool, immediate: Bool = false) {
        isARMode = enabled
        if enabled && is3DMode {
            is3DMode = false
            if immediate { mode3DSpring.snap(to: 0.0) } else { mode3DSpring.animate(to: 0.0) }
        }
        if immediate {
            modeARSpring.snap(to: enabled ? 1.0 : 0.0)
            orbitYawSpring.snap(to: 0.0)
            orbitPitchSpring.snap(to: 0.0)
        } else {
            modeARSpring.animate(to: enabled ? 1.0 : 0.0)
            if !enabled && !is3DMode {
                orbitYawSpring.animate(to: 0.0)
                orbitPitchSpring.animate(to: 0.0)
            }
        }
    }

    public var textEditor: TextEditorState = TextEditorState(text: LivingTextAndXRayLab.defaultEditorialText)
    public var isTextFocused: Bool = false

    private struct WordToken {
        let word: String
        let widthPt: Float
        let utf16Start: Int
        let utf16End: Int
        let isParaBreak: Bool
        let newlineCount: Int
    }
    private struct ReflowSpan {
        let text: String
        let utf16Start: Int
        let utf16End: Int
        let xPt: Float
        let yPt: Float
        let widthPt: Float
        let lineHeightPt: Float
        let fontSizePt: CGFloat
    }
    private var cachedTextSnapshot: String = ""
    private var cachedWordsBySize: [Int: (spacePt: Float, words: [WordToken])] = [:]
    private var cachedWords: [WordToken] = []
    private var cachedFontSizePt: CGFloat = 0
    private var spaceWidthPt: Float = 4.0
    private var laidOutSpans: [ReflowSpan] = []
    private var lastFontSizePt: CGFloat = 15.0
    private var lastLineHeightPt: Float = 24.2
    public private(set) var lastRenderedWordCount: Int = 0
    public var totalWordCount: Int {
        cachedWords.reduce(0) { $0 + ($1.isParaBreak ? 0 : 1) }
    }
    private var videoProvider: VideoTextureProvider?
    private var orbVideoFrame: VideoTextureProvider.VideoFrameTextures?
    private var videoPhase: Float = 0
    private var lastVideoUpdate: CFTimeInterval = 0

    // Sub-mode B: Ghost-Click & 3D X-Ray Agent Debugger
    public var xraySpring = Spring1D.apple(response: 0.42, dampingFraction: 0.82, initial: 1.0)
    public var blockerBugEnabled: Bool = true
    public var lastDiagnostic: RenderScene.GhostClickDiagnostic?
    public var lastDiagnosticJSON: String = ""
    private var lastDiagnosticKey: String = ""
    public var ghostClickPulse: Float = 0
    public var checkoutSuccessCount: Int = 0

    private static let defaultEditorialText = """
Typography has always lived inside rigid rectangles. From movable lead type in fifteenth-century Mainz to modern page-layout systems, words have waited in neat rectangular columns while photographs sat politely in separate boxes beside them.

In 1957, Josef Müller-Brockmann argued that the typographic grid was not a cage, but an optical instrument for guiding the reader's eye. When proportion, negative space, and letterforms agree, a dense page suddenly feels quiet, effortless, and inevitable.

Yet printed paper had one physical constraint that digital glass never inherited: ink dries once. On a luminous display, the measure of a line does not need to stay frozen after the press closes. A paragraph can respond to touch the same way water yields to a pebble.

Drag this glass sphere anywhere across the spread, or click any word to type, edit, select, and right-click live. Watch how every serif line parts around the curved lens, keeping word rhythm intact while preserving crisp margins on both sides of the page.

Early bookmakers in Venice — Aldus Manutius and Francesco Griffo — cut the first humanist serif types to fit into portable octavo editions that travelers could slip into a saddlebag. Clarity at small sizes depended on open counters, balanced serifs, and generous leading.

Five centuries later, those same optical proportions govern comfortable reading on high-density displays. When letterforms align crisply to the physical pixel grid, long passages invite sustained attention without visual fatigue or shimmer.

As the sphere glides across the central gutter, words flow smoothly around its curved silhouette with natural line breaks, while the crystal surface gently bends the light passing behind its edge.

Release the sphere and let momentum carry it to a calm rest. Good craft rarely announces itself — it simply makes every interaction feel lighter, clearer, and more alive than you expected.
"""

    // Gate 30Hz video pacing on orb motion so stopping the orb genuinely drops the display link to 0 Hz!
    public var hasActiveVideo: Bool {
        subMode == .livingText && (autoBounce || isDraggingOrb || length(orbVel) > 5.0)
    }

    public init() {}

    private func ensureWordCache(atlas: GlyphAtlas, fontSizePt: CGFloat) {
        let currentText = textEditor.text
        if currentText != cachedTextSnapshot {
            cachedTextSnapshot = currentText
            cachedWordsBySize.removeAll(keepingCapacity: true)
            cachedWords.removeAll(keepingCapacity: true)
        }
        guard cachedWords.isEmpty || abs(cachedFontSizePt - fontSizePt) > 0.05 else { return }
        let sizeKey = Int((fontSizePt * 10.0).rounded())
        if let entry = cachedWordsBySize[sizeKey] {
            cachedFontSizePt = fontSizePt
            spaceWidthPt = entry.spacePt
            cachedWords = entry.words
            return
        }
        let sp = Float(atlas.measureWidth(text: " ", role: .serifMedium, sizePt: fontSizePt))
        var measured: [WordToken] = []
        let ns = currentText as NSString
        let totalLen = ns.length
        var i = 0
        while i < totalLen {
            let cu = ns.character(at: i)
            if cu == 0x0A { // '\n'
                var end = i + 1
                while end < totalLen && ns.character(at: end) == 0x0A { end += 1 }
                measured.append(WordToken(word: "¶", widthPt: 0, utf16Start: i, utf16End: end, isParaBreak: true, newlineCount: end - i))
                i = end
            } else if cu == 0x20 || cu == 0x09 || cu == 0x0D {
                i += 1
            } else {
                var end = i + 1
                while end < totalLen {
                    let c = ns.character(at: end)
                    if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D { break }
                    end += 1
                }
                let word = ns.substring(with: NSRange(location: i, length: end - i))
                let w = Float(atlas.measureWidth(text: word, role: .serifMedium, sizePt: fontSizePt))
                measured.append(WordToken(word: word, widthPt: w, utf16Start: i, utf16End: end, isParaBreak: false, newlineCount: 0))
                i = end
            }
        }
        cachedWordsBySize[sizeKey] = (sp, measured)
        cachedFontSizePt = fontSizePt
        spaceWidthPt = sp
        cachedWords = measured
    }

    public func step(dt: Float, now: CFTimeInterval, device: MTLDevice?) -> Bool {
        var active = false
        if let dev = device { cachedDevice = dev }
        if subMode == .livingText {
            if mode3DSpring.step(dt: dt) { active = true }
            if modeARSpring.step(dt: dt) { active = true }
            if orbitYawSpring.step(dt: dt) { active = true }
            if orbitPitchSpring.step(dt: dt) { active = true }
            if textStageRect.width > 120 && !isDraggingOrb && (autoBounce || length(orbVel) > 5.0) {
                orbCenter += orbVel * dt
                if !autoBounce { orbVel *= expf(-2.2 * dt) }
                let arFrac = max(0.0, min(1.0, modeARSpring.position))
                let arHalfW = min(Float(textStageRect.width) * 0.34, 340.0)
                let minX = (Float(textStageRect.minX) + orbRadius + 18) * (1.0 - arFrac) + (Float(textStageRect.midX) - arHalfW) * arFrac
                let maxX = max(minX + 10, (Float(textStageRect.maxX) - orbRadius - 18) * (1.0 - arFrac) + (Float(textStageRect.midX) + arHalfW) * arFrac)
                let minY = Float(textStageRect.minY) + 90 + orbRadius
                let arMaxY = Float(textStageRect.minY + textStageRect.height * 0.74) - orbRadius
                let maxY = max(minY + 10, (Float(textStageRect.maxY) - orbRadius - 18) * (1.0 - arFrac) + arMaxY * arFrac)
                if orbCenter.x < minX { orbCenter.x = minX; orbVel.x = abs(orbVel.x) * (autoBounce ? 1.0 : 0.82) }
                if orbCenter.x > maxX { orbCenter.x = maxX; orbVel.x = -abs(orbVel.x) * (autoBounce ? 1.0 : 0.82) }
                if orbCenter.y < minY { orbCenter.y = minY; orbVel.y = abs(orbVel.y) * (autoBounce ? 1.0 : 0.82) }
                if orbCenter.y > maxY { orbCenter.y = maxY; orbVel.y = -abs(orbVel.y) * (autoBounce ? 1.0 : 0.82) }
                active = true
            }
            if let dev = device, (orbVideoFrame == nil || (hasActiveVideo && (now - lastVideoUpdate) >= (1.0 / 32.0))) {
                lastVideoUpdate = now
                videoPhase += 0.055
                if videoProvider == nil { videoProvider = VideoTextureProvider(device: dev) }
                if let pb = VideoTextureProvider.makeProcedural420vBuffer(width: 240, height: 240, phase: videoPhase) {
                    orbVideoFrame = videoProvider?.textures(from: pb)
                }
            }
        } else {
            if xraySpring.step(dt: dt) { active = true }
            if ghostClickPulse > 0.01 {
                ghostClickPulse = max(0, ghostClickPulse - dt * 1.4)
                active = true
            }
        }
        return active
    }

    public func buildScene(ctx: RenderContext, rect: CGRect, hoveredID: String?, pointerPt: CGPoint? = nil, isResizeTestRunning: Bool = false, showCaret: Bool = true) {
        let pad: CGFloat = 18
        let bar = CGRect(x: rect.minX + pad, y: rect.minY + 4, width: rect.width - pad * 2, height: 38)
        let stage = CGRect(x: rect.minX + pad, y: bar.maxY + 10, width: rect.width - pad * 2, height: max(220, rect.maxY - bar.maxY - 58))
        textStageRect = stage

        if subMode == .livingText {
            ctx.drawText("Editorial Reflow", xPt: Float(bar.minX), yPt: Float(bar.minY + 10), role: .semibold, sizePt: 14.5, color: ctx.palette.textPrimary)
            buildLivingText(ctx: ctx, bar: bar, stage: stage, hoveredID: hoveredID, pointerPt: pointerPt, isResizeTestRunning: isResizeTestRunning, showCaret: showCaret)
        } else {
            // Standalone Click Layer Inspector (zero duplicate Reflow tab, zero 820pt toolbar overlap!)
            ctx.drawText("Click Layer Inspector", xPt: Float(bar.minX), yPt: Float(bar.minY + 10), role: .semibold, sizePt: 14.5, color: ctx.palette.textPrimary, maxWidthPt: max(120, bar.width - 420))
            buildGhostClickXRay(ctx: ctx, bar: bar, stage: stage, hoveredID: hoveredID)
        }
    }

    /// Renders the Living Typography spread cleanly inside Motion's `Reflow` tab (no duplicate sub-mode bar!).
    public func buildEmbeddedLivingText(ctx: RenderContext, bar: CGRect, stage: CGRect, hoveredID: String?, pointerPt: CGPoint? = nil, isResizeTestRunning: Bool = false, showCaret: Bool = true, device: MTLDevice? = nil) {
        if let dev = device { cachedDevice = dev }
        subMode = .livingText
        textStageRect = stage
        buildLivingText(ctx: ctx, bar: bar, stage: stage, hoveredID: hoveredID, pointerPt: pointerPt, isResizeTestRunning: isResizeTestRunning, showCaret: showCaret)
    }

    // MARK: - Sub-Mode A: Living Text (120Hz Dynamic Exclusion Silhouette Reflow)

    private struct SpreadPreset {
        let bodyPt: CGFloat
        let lineH: Float
        let orbR: Float
        let headerH: Float
        let marginX: Float
        let colGap: Float
        let titlePt: CGFloat
        let paraMul: Float
        let bottomPad: Float
    }

    private static let spreadPresets: [SpreadPreset] = [
        SpreadPreset(bodyPt: 16.5, lineH: 27.5, orbR: 52.0, headerH: 90.0, marginX: 34.0, colGap: 44.0, titlePt: 22.0, paraMul: 0.72, bottomPad: 24.0),
        SpreadPreset(bodyPt: 15.0, lineH: 24.2, orbR: 52.0, headerH: 80.0, marginX: 30.0, colGap: 38.0, titlePt: 20.5, paraMul: 0.65, bottomPad: 20.0),
        SpreadPreset(bodyPt: 13.5, lineH: 21.2, orbR: 52.0, headerH: 70.0, marginX: 26.0, colGap: 32.0, titlePt: 19.0, paraMul: 0.58, bottomPad: 18.0),
        SpreadPreset(bodyPt: 12.2, lineH: 18.5, orbR: 52.0, headerH: 60.0, marginX: 24.0, colGap: 28.0, titlePt: 17.5, paraMul: 0.50, bottomPad: 14.0),
        SpreadPreset(bodyPt: 11.2, lineH: 16.2, orbR: 52.0, headerH: 54.0, marginX: 20.0, colGap: 24.0, titlePt: 16.0, paraMul: 0.44, bottomPad: 12.0),
        SpreadPreset(bodyPt: 10.0, lineH: 14.2, orbR: 52.0, headerH: 48.0, marginX: 18.0, colGap: 20.0, titlePt: 15.0, paraMul: 0.38, bottomPad: 10.0),
        SpreadPreset(bodyPt: 9.0,  lineH: 12.6, orbR: 52.0, headerH: 44.0, marginX: 16.0, colGap: 18.0, titlePt: 14.0, paraMul: 0.34, bottomPad: 8.0),
        SpreadPreset(bodyPt: 8.2,  lineH: 11.4, orbR: 52.0, headerH: 40.0, marginX: 14.0, colGap: 16.0, titlePt: 13.0, paraMul: 0.30, bottomPad: 6.0)
    ]

    private func buildLivingText(ctx: RenderContext, bar: CGRect, stage: CGRect, hoveredID: String?, pointerPt: CGPoint?, isResizeTestRunning: Bool, showCaret: Bool) {
        let isCompact = bar.width < 700
        let bounceW: CGFloat = isCompact ? 102 : 118
        let bounceBtn = CGRect(x: bar.maxX - bounceW, y: bar.minY + 4, width: bounceW, height: 30)
        ctx.button(id: "lab10_toggle_bounce", rect: bounceBtn, label: autoBounce ? "Auto-Drift" : "Free Drag", symbol: autoBounce ? "circle.circle" : "hand.draw", style: autoBounce ? .accent : .glass, isSelected: autoBounce, isHovered: hoveredID == "lab10_toggle_bounce", fontSizePt: 11.5, radiusPt: 15, layer: .glassChrome, zOrder: 50)

        let resizeW: CGFloat = isResizeTestRunning ? 74 : (isCompact ? 80 : 112)
        let resizeBtn = CGRect(x: bounceBtn.minX - resizeW - 6, y: bar.minY + 4, width: resizeW, height: 30)
        ctx.button(
            id: "btn_resize_torture",
            rect: resizeBtn,
            label: isResizeTestRunning ? "Stop" : (isCompact ? "Resize" : "Resize Test"),
            symbol: isResizeTestRunning ? "stop.fill" : "arrow.up.left.and.arrow.down.right",
            style: isResizeTestRunning ? .accent : .glass,
            isSelected: isResizeTestRunning,
            isHovered: hoveredID == "btn_resize_torture",
            accessibilityLabel: isResizeTestRunning ? "Stop Resize Test" : "Run Resize Test",
            fontSizePt: 11.5,
            radiusPt: 15,
            layer: .glassChrome,
            zOrder: 50
        )

        let btn3DW: CGFloat = 62
        let btn3D = CGRect(x: resizeBtn.minX - btn3DW - 6, y: bar.minY + 4, width: btn3DW, height: 30)
        ctx.button(
            id: "lab10_toggle_3d",
            rect: btn3D,
            label: "3D",
            symbol: "cube.transparent",
            style: is3DMode ? .accent : .glass,
            isSelected: is3DMode,
            isHovered: hoveredID == "lab10_toggle_3d",
            accessibilityLabel: is3DMode ? "Flatten Editorial Spread to 2D" : "Tilt Editorial Spread into 3D Book",
            fontSizePt: 11.5,
            radiusPt: 15,
            layer: .glassChrome,
            zOrder: 50
        )

        let btnARW: CGFloat = 78
        let btnAR = CGRect(x: btn3D.minX - btnARW - 6, y: bar.minY + 4, width: btnARW, height: 30)
        ctx.button(
            id: "lab10_toggle_ar",
            rect: btnAR,
            label: "3D AR",
            symbol: "arkit",
            style: isARMode ? .accent : .glass,
            isSelected: isARMode,
            isHovered: hoveredID == "lab10_toggle_ar",
            accessibilityLabel: isARMode ? "Exit Spatial 3D AR Typography" : "Enter Spatial 3D AR Typography",
            fontSizePt: 11.5,
            radiusPt: 15,
            layer: .glassChrome,
            zOrder: 50
        )

        // Interactive 3D parallax (gentle studio tilt in 3D Book; wide spatial look-around in 3D AR!)
        if (is3DMode || isARMode), let ptr = pointerPt, stage.contains(ptr), !isDraggingTextSelection {
            let nx = Float(max(-1.0, min(1.0, (ptr.x - stage.midX) / max(1, stage.width * 0.5))))
            let ny = Float(max(-1.0, min(1.0, (ptr.y - stage.midY) / max(1, stage.height * 0.5))))
            orbitYawSpring.animate(to: nx * (isARMode ? 0.22 : 0.18))
            orbitPitchSpring.animate(to: -ny * (isARMode ? 0.09 : 0.07))
        } else if !is3DMode && !isARMode {
            orbitYawSpring.animate(to: 0.0)
            orbitPitchSpring.animate(to: 0.0)
        }

        let t3D = max(0.0, min(1.0, mode3DSpring.position))
        let tAR = max(0.0, min(1.0, modeARSpring.position))
        let effective3D = max(t3D, tAR)
        let deskHorizonY = stage.minY + stage.height * 0.785
        let stageCenterPt = SIMD2<Float>(Float(stage.midX), Float(stage.midY))

        if effective3D > 0.001 {
            let pitchRad = (0.54 * t3D + 0.03 * tAR) + orbitPitchSpring.position * effective3D
            let yawRad = (-0.36 * tAR) + orbitYawSpring.position * effective3D
            let foldRad = 0.16 * t3D
            let scaleF = 1.0 - 0.105 * t3D - 0.05 * tAR
            let perspDist = max(920.0, Float(stage.width) * (1.12 * (1.0 - tAR) + 0.88 * tAR))
            let arLayerMask: UInt8 = (tAR > 0.35)
                ? (1 << RenderLayer.cardOverlays.rawValue)
                : (1 << RenderLayer.baseChrome.rawValue)
            activeStage3D = StagePerspective3D(
                amount: effective3D,
                centerPt: stageCenterPt,
                pitchRad: pitchRad,
                yawRad: yawRad,
                foldRad: foldRad,
                scaleFactor: scaleF,
                perspDistPt: perspDist,
                glyphExtrudeDepthPt: 15.5 * tAR, // Flat crisp ink on 3D Book; deep 3D crystal extrusion strictly in 3D AR!
                arCrystalStrength: tAR,
                arDeskHorizonYPt: tAR > 0.01 ? Float(deskHorizonY) : 0.0,
                layerMask: arLayerMask
            )
            ctx.stage3D = activeStage3D
        } else {
            activeStage3D = .flat
            ctx.stage3D = .flat
        }

        // Spatial 3D AR Twilight Study Room Backdrop (rendered flat on `.baseChrome`/`.cards` while 3D AR crystal text floats on `.cardOverlays`!)
        if tAR > 0.001 {
            if arRoomTexture == nil {
                arRoomTexture = ShowcasePhotoLibrary.shared.resourceTexture(named: "ar_twilight_study.jpg", device: cachedDevice ?? MTLCreateSystemDefaultDevice())
            }
            ctx.addSoftShadow(stage, radiusPt: 18, sigmaPt: 20, offsetYPt: 10, color: SIMD4<Float>(0, 0, 0, 0.36 * tAR), layer: .baseChrome)
            if let roomTex = arRoomTexture {
                let imgAspect = Float(roomTex.width) / max(1.0, Float(roomTex.height))
                let viewAspect = Float(stage.width) / max(1.0, Float(stage.height))
                var uvRect = SIMD4<Float>(0, 0, 1, 1)
                if viewAspect > imgAspect {
                    let hFrac = imgAspect / viewAspect
                    let y0 = (1.0 - hFrac) * 0.55 // anchor slightly toward lower desk so wooden tabletop stays in frame!
                    uvRect = SIMD4<Float>(0, y0, 1, y0 + hFrac)
                } else {
                    let wFrac = viewAspect / imgAspect
                    let x0 = (1.0 - wFrac) * 0.5
                    uvRect = SIMD4<Float>(x0, 0, x0 + wFrac, 1)
                }
                ctx.addCard(
                    stage,
                    radiusPt: 18.0,
                    border: SIMD4<Float>(1, 1, 1, 0.14 * tAR),
                    borderWidthPt: 0.75,
                    shadowStrength: 0.35 * tAR,
                    rgbaTexture: roomTex,
                    uvRectOverride: uvRect,
                    opacity: tAR,
                    layer: .baseChrome
                )
            } else {
                ctx.addRect(stage, radiusPt: 18, fill: SIMD4<Float>(0.08, 0.09, 0.12, tAR), fillBottom: SIMD4<Float>(0.15, 0.10, 0.07, tAR), layer: .baseChrome, bypassEraMorph: true)
            }
            // Subtle atmospheric dark vignette behind center wall for razor-sharp 3D crystal letter contrast
            ctx.addRect(stage, radiusPt: 18, fill: SIMD4<Float>(0.03, 0.04, 0.06, 0.22 * tAR), fillBottom: SIMD4<Float>(0.02, 0.02, 0.03, 0.06 * tAR), border: SIMD4<Float>(1, 1, 1, 0.14 * tAR), borderWidthPt: 0.75, layer: .cards, bypassEraMorph: true)

            // Live caustic shimmer pools on the polished walnut wooden desk below the floating 3D crystal typography & sphere!
            let deskClip = CGRect(x: stage.minX + 1, y: deskHorizonY, width: stage.width - 2, height: max(20, stage.maxY - deskHorizonY - 1))
            let orbDeskX = activeStage3D.project(pagePt: CGPoint(x: CGFloat(orbCenter.x), y: CGFloat(orbCenter.y))).screenPt.x
            let coolStreak = CGRect(x: stage.midX - stage.width * 0.28, y: deskHorizonY + 12, width: stage.width * 0.28, height: max(36, (stage.maxY - deskHorizonY) * 0.56))
            ctx.addSoftShadow(coolStreak, radiusPt: 22, sigmaPt: 34, offsetYPt: 0, color: SIMD4<Float>(0.50, 0.74, 1.0, 0.20 * tAR), clipPt: deskClip, layer: .cards)
            let warmStreak = CGRect(x: stage.midX - stage.width * 0.08, y: deskHorizonY + 8, width: stage.width * 0.34, height: max(36, (stage.maxY - deskHorizonY) * 0.58))
            ctx.addSoftShadow(warmStreak, radiusPt: 22, sigmaPt: 34, offsetYPt: 0, color: SIMD4<Float>(1.0, 0.78, 0.50, 0.22 * tAR), clipPt: deskClip, layer: .cards)
            let sphereCaustic = CGRect(x: orbDeskX - 58, y: deskHorizonY + 6, width: 116, height: 30)
            ctx.addSoftShadow(sphereCaustic, radiusPt: 15, sigmaPt: 22, offsetYPt: 0, color: SIMD4<Float>(0.76, 0.88, 1.0, 0.28 * tAR), clipPt: deskClip, layer: .cards)
        }

        let spreadClip: CGRect? = (effective3D > 0.001) ? nil : stage
        let spreadFill = ctx.palette.isLight
            ? SIMD4<Float>(0.975, 0.968, 0.952, 0.98)
            : SIMD4<Float>(0.085, 0.092, 0.115, 0.95)
        let focusBorder = isTextFocused ? ctx.palette.accent : ctx.palette.borderStrong
        let focusBorderW: Float = isTextFocused ? 1.25 : 0.75
        let paperVis = max(0.0, 1.0 - tAR)

        if t3D > 0.001 && paperVis > 0.005 {
            // Hinged 3D Open-Book Spread: two abutting pages meeting cleanly at the center spine (`stage.midX`)
            // (Hardcover cloth boards & paper-stack extrusion preserved; text remains crisp flat ink on the pages!)
            let halfW = stage.width * 0.5
            let leftPage = CGRect(x: stage.minX, y: stage.minY, width: halfW, height: stage.height)
            let rightPage = CGRect(x: stage.midX, y: stage.minY, width: halfW, height: stage.height)

            // Studio desk shadow cast beneath the floating 3D open book
            let floorOffsetY = CGFloat(10.0 + 22.0 * t3D)
            ctx.addSoftShadow(leftPage.offsetBy(dx: 0, dy: floorOffsetY), radiusPt: 14, sigmaPt: 26 + 14 * t3D, offsetYPt: 10, color: SIMD4<Float>(0, 0, 0, (ctx.palette.isLight ? 0.14 : 0.46) * (0.6 + 0.4 * t3D) * paperVis), layer: .baseChrome)
            ctx.addSoftShadow(rightPage.offsetBy(dx: 0, dy: floorOffsetY), radiusPt: 14, sigmaPt: 26 + 14 * t3D, offsetYPt: 10, color: SIMD4<Float>(0, 0, 0, (ctx.palette.isLight ? 0.14 : 0.46) * (0.6 + 0.4 * t3D) * paperVis), layer: .baseChrome)

            // Thick hardcover cloth book boards protruding slightly past the open pages
            let boardPad = CGFloat(6.0 * t3D)
            let boardCol = ctx.palette.isLight
                ? SIMD4<Float>(0.22, 0.24, 0.30, 0.96 * t3D * paperVis)
                : SIMD4<Float>(0.04, 0.045, 0.062, 0.98 * t3D * paperVis)
            let boardBorder = ctx.palette.isLight
                ? SIMD4<Float>(0.12, 0.14, 0.18, 0.65 * t3D * paperVis)
                : SIMD4<Float>(0.28, 0.33, 0.44, 0.45 * t3D * paperVis)
            ctx.addRect(CGRect(x: leftPage.minX - boardPad, y: leftPage.minY - boardPad * 0.6, width: leftPage.width + boardPad, height: leftPage.height + boardPad * 2.1), radiusPt: 13, fill: boardCol, border: boardBorder, borderWidthPt: 0.85, layer: .baseChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: rightPage.minX, y: rightPage.minY - boardPad * 0.6, width: rightPage.width + boardPad, height: rightPage.height + boardPad * 2.1), radiusPt: 13, fill: boardCol, border: boardBorder, borderWidthPt: 0.85, layer: .baseChrome, bypassEraMorph: true)

            // Physical paper-stack thickness slab along the lower edges of both open-book pages
            let slabH = CGFloat(7.5 * t3D)
            let slabCol = ctx.palette.isLight
                ? SIMD4<Float>(0.85, 0.835, 0.80, 0.98 * t3D * paperVis)
                : SIMD4<Float>(0.16, 0.175, 0.22, 0.98 * t3D * paperVis)
            if slabH > 0.4 {
                ctx.addRect(CGRect(x: leftPage.minX + 4, y: leftPage.maxY - 2, width: leftPage.width - 4, height: slabH + 2), radiusPt: 4, fill: slabCol, layer: .baseChrome, bypassEraMorph: true)
                ctx.addRect(CGRect(x: rightPage.minX, y: rightPage.maxY - 2, width: rightPage.width - 4, height: slabH + 2), radiusPt: 4, fill: slabCol * SIMD4<Float>(0.92, 0.92, 0.94, 1.0), layer: .baseChrome, bypassEraMorph: true)
            }

            // Directional studio lighting across left vs right hinged book pages
            let yawShade = orbitYawSpring.position * t3D * 0.08
            let leftTint = ctx.palette.isLight ? (0.010 * t3D + yawShade) : (0.012 * t3D + yawShade)
            let rightTint = ctx.palette.isLight ? (-0.016 * t3D - yawShade) : (-0.008 * t3D - yawShade)
            let leftFill = SIMD4<Float>(max(0, min(1, spreadFill.x + leftTint)), max(0, min(1, spreadFill.y + leftTint)), max(0, min(1, spreadFill.z + leftTint)), spreadFill.w * paperVis)
            let rightFill = SIMD4<Float>(max(0, min(1, spreadFill.x + rightTint)), max(0, min(1, spreadFill.y + rightTint)), max(0, min(1, spreadFill.z + rightTint)), spreadFill.w * paperVis)

            ctx.addRect(leftPage, radiusPt: 10, fill: leftFill, border: focusBorder * SIMD4<Float>(1, 1, 1, paperVis), borderWidthPt: focusBorderW, layer: .baseChrome)
            ctx.addRect(rightPage, radiusPt: 10, fill: rightFill, border: focusBorder * SIMD4<Float>(1, 1, 1, paperVis), borderWidthPt: focusBorderW, layer: .baseChrome)

            // Smooth feathered open-book center spine crease ambient occlusion (zero visible step bands!)
            let spineBase = (ctx.palette.isLight ? 0.14 : 0.36) * t3D * paperVis
            let featherWidths: [(CGFloat, Float)] = [(42, 0.08), (28, 0.12), (18, 0.18), (10, 0.28), (4, 0.44)]
            for (fw, weight) in featherWidths {
                let col = SIMD4<Float>(0, 0, 0, spineBase * weight)
                ctx.addRect(CGRect(x: leftPage.maxX - fw, y: leftPage.minY + 2, width: fw, height: leftPage.height - 4), fill: col, layer: .baseChrome, bypassEraMorph: true)
                ctx.addRect(CGRect(x: rightPage.minX, y: rightPage.minY + 2, width: fw, height: rightPage.height - 4), fill: col, layer: .baseChrome, bypassEraMorph: true)
            }
        } else if paperVis > 0.005 {
            ctx.addSoftShadow(stage, radiusPt: 18, sigmaPt: 18, offsetYPt: 8, color: SIMD4<Float>(0, 0, 0, (ctx.palette.isLight ? 0.08 : 0.30) * paperVis))
            ctx.addRect(stage, radiusPt: 18, fill: SIMD4<Float>(spreadFill.x, spreadFill.y, spreadFill.z, spreadFill.w * paperVis), border: focusBorder * SIMD4<Float>(1, 1, 1, paperVis), borderWidthPt: focusBorderW)
        }
        let editorHitRect: CGRect
        if activeStage3D.amount > 0.001 {
            let pts = [
                activeStage3D.project(pagePt: CGPoint(x: stage.minX, y: stage.minY)).screenPt,
                activeStage3D.project(pagePt: CGPoint(x: stage.midX, y: stage.minY)).screenPt,
                activeStage3D.project(pagePt: CGPoint(x: stage.maxX, y: stage.minY)).screenPt,
                activeStage3D.project(pagePt: CGPoint(x: stage.minX, y: stage.maxY)).screenPt,
                activeStage3D.project(pagePt: CGPoint(x: stage.midX, y: stage.maxY)).screenPt,
                activeStage3D.project(pagePt: CGPoint(x: stage.maxX, y: stage.maxY)).screenPt
            ]
            let minX = pts.map(\.x).min() ?? stage.minX
            let maxX = pts.map(\.x).max() ?? stage.maxX
            let minY = pts.map(\.y).min() ?? stage.minY
            let maxY = pts.map(\.y).max() ?? stage.maxY
            editorHitRect = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        } else {
            editorHitRect = stage
        }
        ctx.registerHit(HitRegion(id: "lab10_reflow_editor", rectPt: editorHitRect, zOrder: 1, role: .textArea, label: "Editorial Reflow Text", value: textEditor.text))

        func measureLayout(preset: SpreadPreset, col1LimitY: Float, draw: Bool) -> (col1EndY: Float, col2EndY: Float, nextWord: Int, renderedWords: Int) {
            ensureWordCache(atlas: ctx.atlas, fontSizePt: preset.bodyPt)
            if draw {
                laidOutSpans.removeAll(keepingCapacity: true)
                lastFontSizePt = preset.bodyPt
                lastLineHeightPt = preset.lineH
            }
            let textTop = Float(stage.minY) + preset.headerH
            let textBot = Float(stage.maxY) - preset.bottomPad
            let colW = (Float(stage.width) - preset.marginX * 2 - preset.colGap) * 0.5
            let exclPad: Float = preset.orbR >= 50 ? 14.0 : 10.0
            let effR = preset.orbR + exclPad
            let lh = preset.lineH
            let selRange = textEditor.selectionUTF16
            let hasSel = !selRange.isEmpty
            let selCol = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, ctx.palette.isLight ? 0.24 : 0.36)
            var caretDrawn = false

            var wordIdx = 0
            var renderedWords = 0
            var endY0 = textTop
            var endY1 = textTop
            for col in 0..<2 {
                let colX0 = Float(stage.minX) + preset.marginX + Float(col) * (colW + preset.colGap)
                let colX1 = colX0 + colW
                let colMaxY = (col == 0) ? min(textBot, col1LimitY) : textBot
                var y = textTop

                if col == 1 && wordIdx < cachedWords.count && cachedWords[wordIdx].isParaBreak {
                    wordIdx += 1
                }

                while y + lh <= colMaxY && wordIdx < cachedWords.count {
                    if cachedWords[wordIdx].isParaBreak {
                        let tok = cachedWords[wordIdx]
                        wordIdx += 1
                        let n = max(1, tok.newlineCount)
                        // n == 1: single line break (y already advanced 1 line); n == 2: editorial paragraph gap;
                        // n >= 3: render every additional blank line so hitting Enter multiple times visibly opens space!
                        let startBlankY = y
                        if n == 2 {
                            y += lh * preset.paraMul
                        } else if n >= 3 {
                            y += lh * preset.paraMul + Float(n - 2) * lh
                        }
                        if draw {
                            // Register clickable empty-line spans & draw caret cleanly on blank lines!
                            for nlIdx in 1...n {
                                let nlUTF16 = tok.utf16Start + nlIdx
                                let nlY: Float = (nlIdx == 1) ? startBlankY : (startBlankY + Float(nlIdx - 1) * lh)
                                if nlY + lh <= colMaxY {
                                    laidOutSpans.append(ReflowSpan(
                                        text: "",
                                        utf16Start: nlUTF16,
                                        utf16End: nlUTF16,
                                        xPt: colX0,
                                        yPt: nlY,
                                        widthPt: colW,
                                        lineHeightPt: lh,
                                        fontSizePt: preset.bodyPt
                                    ))
                                    if isTextFocused && !hasSel && !caretDrawn && textEditor.caretUTF16 == nlUTF16 {
                                        if showCaret {
                                            ctx.addRect(CGRect(x: CGFloat(colX0), y: CGFloat(nlY + 1), width: 1.8, height: CGFloat(lh - 3)), radiusPt: 0.9, fill: ctx.palette.accent, clipPt: spreadClip)
                                        }
                                        caretDrawn = true
                                    }
                                }
                            }
                        }
                        continue
                    }
                    let lineMidY = y + lh * 0.5
                    let dy = abs(lineMidY - orbCenter.y)
                    var spans: [(Float, Float)] = []
                    if dy < effR {
                        let halfChord = sqrtf(max(0, effR * effR - dy * dy))
                        let cutL = orbCenter.x - halfChord
                        let cutR = orbCenter.x + halfChord
                        if cutL > colX0 + 28 { spans.append((colX0, min(colX1, cutL))) }
                        if cutR < colX1 - 28 { spans.append((max(colX0, cutR), colX1)) }
                    } else {
                        spans.append((colX0, colX1))
                    }

                    for (sx0, sx1) in spans {
                        var cursor = sx0
                        let avail = sx1 - sx0
                        guard avail > 28 else { continue }
                        var lineText = ""
                        var spanStartUTF16 = -1
                        var spanEndUTF16 = -1
                        while wordIdx < cachedWords.count {
                            let w = cachedWords[wordIdx]
                            if w.isParaBreak { break }
                            let needed = lineText.isEmpty ? w.widthPt : (spaceWidthPt + w.widthPt)
                            if cursor - sx0 + needed > avail {
                                break
                            }
                            if spanStartUTF16 < 0 { spanStartUTF16 = w.utf16Start }
                            spanEndUTF16 = w.utf16End
                            lineText += lineText.isEmpty ? w.word : (" " + w.word)
                            cursor += needed
                            wordIdx += 1
                            renderedWords += 1
                        }
                        if draw && !lineText.isEmpty {
                            let spanW = cursor - sx0
                            laidOutSpans.append(ReflowSpan(
                                text: lineText,
                                utf16Start: spanStartUTF16,
                                utf16End: spanEndUTF16,
                                xPt: sx0,
                                yPt: y,
                                widthPt: spanW,
                                lineHeightPt: lh,
                                fontSizePt: preset.bodyPt
                            ))

                            // Draw curved selection highlight following the orb exclusion silhouette!
                            if hasSel && selRange.lowerBound < spanEndUTF16 && selRange.upperBound > spanStartUTF16 {
                                let nsLine = lineText as NSString
                                let localS = max(0, min(nsLine.length, selRange.lowerBound - spanStartUTF16))
                                let localE = max(localS, min(nsLine.length, selRange.upperBound - spanStartUTF16))
                                let preW = localS > 0 ? Float(ctx.atlas.measureWidth(text: nsLine.substring(to: localS), role: .serifMedium, sizePt: preset.bodyPt)) : 0
                                let selW = localE > localS ? Float(ctx.atlas.measureWidth(text: nsLine.substring(with: NSRange(location: localS, length: localE - localS)), role: .serifMedium, sizePt: preset.bodyPt)) : 4.0
                                let selR = CGRect(x: CGFloat(sx0 + preW - 1), y: CGFloat(y - 1), width: CGFloat(max(4, selW + 2)), height: CGFloat(lh - 2))
                                ctx.addRect(selR, radiusPt: 3.0, fill: selCol, clipPt: spreadClip, layer: .baseChrome, bypassEraMorph: true)
                            }

                            ctx.drawText(lineText, xPt: sx0, yPt: y, role: .serifMedium, sizePt: preset.bodyPt, color: ctx.palette.textPrimary, clipPt: spreadClip, layer: .baseChrome)

                            // Draw live blinking caret inside the curving editorial text!
                            if isTextFocused && showCaret && !hasSel && !caretDrawn {
                                let cOff = textEditor.caretUTF16
                                if cOff >= spanStartUTF16 && cOff <= spanEndUTF16 + 1 {
                                    let nsLine = lineText as NSString
                                    let localC = max(0, min(nsLine.length, cOff - spanStartUTF16))
                                    let cx = sx0 + (localC > 0 ? Float(ctx.atlas.measureWidth(text: nsLine.substring(to: localC), role: .serifMedium, sizePt: preset.bodyPt)) : 0)
                                    ctx.addRect(CGRect(x: CGFloat(cx), y: CGFloat(y), width: 2.0, height: CGFloat(preset.bodyPt * 1.25)), radiusPt: 1.0, fill: ctx.palette.accent, clipPt: spreadClip, layer: .baseChrome, bypassEraMorph: true)
                                    caretDrawn = true
                                }
                            }
                        }
                    }
                    y += lh
                }
                if col == 0 { endY0 = y } else { endY1 = y }
            }
            return (endY0, endY1, wordIdx, renderedWords)
        }

        // Clamp orb inside stage before content-fit preset selection
        if orbCenter.x < Float(stage.minX) || orbCenter.x > Float(stage.maxX) || orbCenter.y < Float(stage.minY + 60) || orbCenter.y > Float(stage.maxY) {
            orbCenter = SIMD2<Float>(Float(stage.midX), Float(stage.minY) + 70 + Float(stage.height - 70) * 0.42)
        }

        let activeOrbR: Float
        let isCompactHeader: Bool
        if tAR > 0.35 {
            // Spatial 3D AR Composition: grand floating 3D crystal serif headline + spacious single-column editable prose above the walnut desk!
            let arBodyPt: CGFloat = stage.height < 520 ? 17.5 : 21.5
            let arLineH: Float = Float(arBodyPt) * 1.44
            let arTitlePt: CGFloat = stage.height < 520 ? 36.0 : 48.0
            let arColW: Float = min(Float(stage.width) * 0.54, 620.0)
            let arColX0: Float = Float(stage.midX) - arColW * 0.54
            let arColX1: Float = arColX0 + arColW
            let arTitleY: Float = Float(stage.minY) + (stage.height < 520 ? 18.0 : 28.0)
            let arTextTop: Float = arTitleY + Float(arTitlePt) + 18.0
            let arTextBot: Float = Float(deskHorizonY) - 34.0
            activeOrbR = stage.height < 520 ? 44.0 : 52.0
            isCompactHeader = stage.height < 520

            let arInk = SIMD4<Float>(0.96, 0.98, 1.0, 0.98)
            ctx.drawText("Living Typography", xPt: arColX0, yPt: arTitleY, role: .serifMedium, sizePt: arTitlePt, color: arInk, clipPt: spreadClip, layer: .cardOverlays)

            ensureWordCache(atlas: ctx.atlas, fontSizePt: arBodyPt)
            laidOutSpans.removeAll(keepingCapacity: true)
            lastFontSizePt = arBodyPt
            lastLineHeightPt = arLineH
            let effR = activeOrbR + 14.0
            let selRange = textEditor.selectionUTF16
            let hasSel = !selRange.isEmpty
            let selCol = SIMD4<Float>(0.36, 0.68, 1.0, 0.34)
            var caretDrawn = false
            var wordIdx = 0
            var renderedWords = 0
            var y = arTextTop

            while y + arLineH <= arTextBot && wordIdx < cachedWords.count {
                if cachedWords[wordIdx].isParaBreak {
                    let tok = cachedWords[wordIdx]
                    wordIdx += 1
                    let n = max(1, tok.newlineCount)
                    let startBlankY = y
                    if n == 2 {
                        y += arLineH * 0.62
                    } else if n >= 3 {
                        y += arLineH * 0.62 + Float(n - 2) * arLineH
                    }
                    for nlIdx in 1...n {
                        let nlUTF16 = tok.utf16Start + nlIdx
                        let nlY: Float = (nlIdx == 1) ? startBlankY : (startBlankY + Float(nlIdx - 1) * arLineH)
                        if nlY + arLineH <= arTextBot {
                            laidOutSpans.append(ReflowSpan(text: "", utf16Start: nlUTF16, utf16End: nlUTF16, xPt: arColX0, yPt: nlY, widthPt: arColW, lineHeightPt: arLineH, fontSizePt: arBodyPt))
                            if isTextFocused && !hasSel && !caretDrawn && textEditor.caretUTF16 == nlUTF16 {
                                if showCaret {
                                    ctx.addRect(CGRect(x: CGFloat(arColX0), y: CGFloat(nlY + 1), width: 2.0, height: CGFloat(arLineH - 4)), radiusPt: 1.0, fill: SIMD4<Float>(0.45, 0.78, 1.0, 0.95), clipPt: spreadClip, layer: .cardOverlays, bypassEraMorph: true)
                                }
                                caretDrawn = true
                            }
                        }
                    }
                    continue
                }
                let lineMidY = y + arLineH * 0.5
                let dy = abs(lineMidY - orbCenter.y)
                var spans: [(Float, Float)] = []
                if dy < effR {
                    let halfChord = sqrtf(max(0, effR * effR - dy * dy))
                    let cutL = orbCenter.x - halfChord
                    let cutR = orbCenter.x + halfChord
                    if cutL > arColX0 + 36 { spans.append((arColX0, min(arColX1, cutL))) }
                    if cutR < arColX1 - 36 { spans.append((max(arColX0, cutR), arColX1)) }
                } else {
                    spans.append((arColX0, arColX1))
                }

                for (sx0, sx1) in spans {
                    var cursor = sx0
                    let avail = sx1 - sx0
                    guard avail > 36 else { continue }
                    var lineText = ""
                    var spanStartUTF16 = -1
                    var spanEndUTF16 = -1
                    while wordIdx < cachedWords.count {
                        let w = cachedWords[wordIdx]
                        if w.isParaBreak { break }
                        let needed = lineText.isEmpty ? w.widthPt : (spaceWidthPt + w.widthPt)
                        if cursor - sx0 + needed > avail { break }
                        if spanStartUTF16 < 0 { spanStartUTF16 = w.utf16Start }
                        spanEndUTF16 = w.utf16End
                        lineText += lineText.isEmpty ? w.word : (" " + w.word)
                        cursor += needed
                        wordIdx += 1
                        renderedWords += 1
                    }
                    if !lineText.isEmpty {
                        let spanW = cursor - sx0
                        laidOutSpans.append(ReflowSpan(text: lineText, utf16Start: spanStartUTF16, utf16End: spanEndUTF16, xPt: sx0, yPt: y, widthPt: spanW, lineHeightPt: arLineH, fontSizePt: arBodyPt))
                        if hasSel && selRange.lowerBound < spanEndUTF16 && selRange.upperBound > spanStartUTF16 {
                            let nsLine = lineText as NSString
                            let localS = max(0, min(nsLine.length, selRange.lowerBound - spanStartUTF16))
                            let localE = max(localS, min(nsLine.length, selRange.upperBound - spanStartUTF16))
                            let preW = localS > 0 ? Float(ctx.atlas.measureWidth(text: nsLine.substring(to: localS), role: .serifMedium, sizePt: arBodyPt)) : 0
                            let selW = localE > localS ? Float(ctx.atlas.measureWidth(text: nsLine.substring(with: NSRange(location: localS, length: localE - localS)), role: .serifMedium, sizePt: arBodyPt)) : 4.0
                            let selR = CGRect(x: CGFloat(sx0 + preW - 1), y: CGFloat(y - 1), width: CGFloat(max(4, selW + 2)), height: CGFloat(arLineH - 3))
                            ctx.addRect(selR, radiusPt: 3.0, fill: selCol, clipPt: spreadClip, layer: .cardOverlays, bypassEraMorph: true)
                        }
                        ctx.drawText(lineText, xPt: sx0, yPt: y, role: .serifMedium, sizePt: arBodyPt, color: arInk, clipPt: spreadClip, layer: .cardOverlays)
                        if isTextFocused && showCaret && !hasSel && !caretDrawn {
                            let cOff = textEditor.caretUTF16
                            if cOff >= spanStartUTF16 && cOff <= spanEndUTF16 + 1 {
                                let nsLine = lineText as NSString
                                let localC = max(0, min(nsLine.length, cOff - spanStartUTF16))
                                let cx = sx0 + (localC > 0 ? Float(ctx.atlas.measureWidth(text: nsLine.substring(to: localC), role: .serifMedium, sizePt: arBodyPt)) : 0)
                                ctx.addRect(CGRect(x: CGFloat(cx), y: CGFloat(y), width: 2.2, height: CGFloat(arBodyPt * 1.25)), radiusPt: 1.0, fill: SIMD4<Float>(0.45, 0.78, 1.0, 0.96), clipPt: spreadClip, layer: .cardOverlays, bypassEraMorph: true)
                                caretDrawn = true
                            }
                        }
                    }
                }
                y += arLineH
            }
            lastRenderedWordCount = renderedWords

            // Floating crystalline page folio ("27") hovering gracefully just above the walnut tabletop!
            let folioStr = "27"
            let fw = Float(ctx.atlas.measureWidth(text: folioStr, role: .serifMedium, sizePt: 16.0))
            ctx.drawText(folioStr, xPt: arColX0 + arColW * 0.5 - fw * 0.5, yPt: Float(deskHorizonY) - 22.0, role: .serifMedium, sizePt: 16.0, color: SIMD4<Float>(0.96, 0.97, 1.0, 0.96), clipPt: spreadClip, layer: .cardOverlays)
        } else {
            // Measured content-fit selection: pick the LARGEST editorial typography scale that fits 100% of all words!
            var chosen = Self.spreadPresets.last!
            var fullMeasure: (col1EndY: Float, col2EndY: Float, nextWord: Int, renderedWords: Int)? = nil
            for candidate in Self.spreadPresets {
                let m = measureLayout(preset: candidate, col1LimitY: Float(stage.maxY) - candidate.bottomPad, draw: false)
                if m.nextWord >= cachedWords.count {
                    chosen = candidate
                    fullMeasure = m
                    break
                }
            }
            let resolvedFullMeasure = fullMeasure ?? measureLayout(preset: chosen, col1LimitY: Float(stage.maxY) - chosen.bottomPad, draw: false)

            // Serene editorial magazine spread header (stays cleanly on left page when folded in 3D so zero glyphs straddle the spine!)
            isCompactHeader = chosen.headerH < 72
            let colW = (stage.width - CGFloat(chosen.marginX * 2) - CGFloat(chosen.colGap)) * 0.5
            let titleMaxW = (t3D > 0.001) ? colW : (stage.width - CGFloat(chosen.marginX * 2))
            ctx.drawText("EDITORIAL REFLOW · CLICK TO EDIT & SELECT", xPt: Float(stage.minX) + chosen.marginX, yPt: Float(stage.minY) + (isCompactHeader ? 10 : 22), role: .semibold, sizePt: isCompactHeader ? 9.5 : 10.5, color: ctx.palette.accent)
            ctx.drawText("Drag the glass sphere, or type right into the live spread.", xPt: Float(stage.minX) + chosen.marginX, yPt: Float(stage.minY) + (isCompactHeader ? 23 : 40), role: .serifMedium, sizePt: chosen.titlePt, color: ctx.palette.textPrimary, maxWidthPt: titleMaxW)
            if t3D > 0.001 {
                // Matching right-page running folio & split page rules in 3D open-book mode
                let folio = "3D OPEN-BOOK METAL SPREAD · 120 HZ"
                let fw = Float(ctx.atlas.measureWidth(text: folio, role: .semibold, sizePt: isCompactHeader ? 9.5 : 10.5))
                ctx.drawText(folio, xPt: Float(stage.maxX) - chosen.marginX - fw, yPt: Float(stage.minY) + (isCompactHeader ? 10 : 22), role: .semibold, sizePt: isCompactHeader ? 9.5 : 10.5, color: ctx.palette.textMuted, opacity: t3D)
                let rightSub = "True 1/w perspective typography with live ray–plane editing."
                let rsw = Float(ctx.atlas.measureWidth(text: rightSub, role: .serifMedium, sizePt: max(12.0, chosen.titlePt - 5.0)))
                ctx.drawText(rightSub, xPt: max(Float(stage.midX) + chosen.colGap * 0.5, Float(stage.maxX) - chosen.marginX - rsw), yPt: Float(stage.minY) + (isCompactHeader ? 24 : 43), role: .serifMedium, sizePt: max(12.0, chosen.titlePt - 5.0), color: ctx.palette.textSecondary, opacity: t3D * 0.85, maxWidthPt: colW)

                let ruleY = stage.minY + CGFloat(chosen.headerH - 16)
                ctx.addRect(CGRect(x: stage.minX + CGFloat(chosen.marginX), y: ruleY, width: colW, height: 0.75), fill: ctx.palette.border, layer: .baseChrome)
                ctx.addRect(CGRect(x: stage.midX + CGFloat(chosen.colGap * 0.5), y: ruleY, width: colW, height: 0.75), fill: ctx.palette.border, layer: .baseChrome)
            } else {
                ctx.addRect(CGRect(x: stage.minX + CGFloat(chosen.marginX), y: stage.minY + CGFloat(chosen.headerH - 16), width: stage.width - CGFloat(chosen.marginX * 2), height: 0.75), fill: ctx.palette.border)
            }

            let textTop = Float(stage.minY) + chosen.headerH
            let textBot = Float(stage.maxY) - chosen.bottomPad
            let lh = chosen.lineH

            // Binary-search balanced column break in 8 tiny arithmetic iterations (< 0.02 ms) so both columns end evenly!
            var balancedLimitY = textBot
            if resolvedFullMeasure.nextWord >= cachedWords.count && resolvedFullMeasure.col1EndY > resolvedFullMeasure.col2EndY + lh * 1.5 {
                var lo = textTop + lh * 4
                var hi = textBot
                for _ in 0..<8 {
                    let mid = (lo + hi) * 0.5
                    let res = measureLayout(preset: chosen, col1LimitY: mid, draw: false)
                    if res.nextWord < cachedWords.count || res.col2EndY > res.col1EndY + lh * 0.5 {
                        lo = mid
                    } else {
                        hi = mid
                    }
                }
                balancedLimitY = hi
            }
            let finalPass = measureLayout(preset: chosen, col1LimitY: balancedLimitY, draw: true)
            lastRenderedWordCount = finalPass.renderedWords
            activeOrbR = chosen.orbR
        }

        // Analytical Ray-Traced 3D Crystal Sphere — morphs seamlessly from 2D Liquid Glass orb into a physical
        // Zeiss optical glass sphere refracting the live typography & twilight study room with RGB dispersion!
        orbRadius = activeOrbR
        let orbLiftZ: Float = 2.0 * t3D + 12.0 * tAR
        let orbProj = activeStage3D.project(pagePt: CGPoint(x: CGFloat(orbCenter.x), y: CGFloat(orbCenter.y)), liftZPt: orbLiftZ)
        let projOrbR = activeOrbR * activeStage3D.scaleFactor / orbProj.w
        lastProjectedOrbCenterPt = orbProj.screenPt
        lastProjectedOrbRadiusPt = projOrbR

        let orbRect = CGRect(
            x: orbProj.screenPt.x - CGFloat(projOrbR),
            y: orbProj.screenPt.y - CGFloat(projOrbR),
            width: CGFloat(projOrbR * 2),
            height: CGFloat(projOrbR * 2)
        )
        let orbClip: CGRect? = (effective3D > 0.001) ? nil : stage
        let is1984Orb = AppleUIEra.semanticWeights(for: ctx.eraProgress).w84 > 0.5
        let flatOrbVis = max(0.0, 1.0 - effective3D)
        if !is1984Orb {
            if t3D > 0.01 && paperVis > 0.05 {
                // Tight contact AO + directional cast shadow + luminous focused optical caustic directly on the 3D paper!
                let aoRect = CGRect(
                    x: CGFloat(orbCenter.x - activeOrbR * 0.94 + 2.0 * t3D),
                    y: CGFloat(orbCenter.y - activeOrbR * 0.94 + 4.0 * t3D),
                    width: CGFloat(activeOrbR * 1.88),
                    height: CGFloat(activeOrbR * 1.88)
                )
                ctx.addSoftShadow(aoRect, radiusPt: activeOrbR * 0.94, sigmaPt: 11, offsetYPt: 2, color: SIMD4<Float>(0, 0, 0, (ctx.palette.isLight ? 0.28 : 0.68) * t3D * paperVis), layer: .baseChrome)
                let castR = activeOrbR * (1.0 + 0.09 * t3D)
                let castRect = CGRect(
                    x: CGFloat(orbCenter.x - castR + 14.0 * t3D),
                    y: CGFloat(orbCenter.y - castR + 19.0 * t3D),
                    width: CGFloat(castR * 2),
                    height: CGFloat(castR * 2)
                )
                ctx.addSoftShadow(castRect, radiusPt: castR, sigmaPt: 18 + 8 * t3D, offsetYPt: 3, color: SIMD4<Float>(0, 0, 0, (ctx.palette.isLight ? 0.24 : 0.56) * t3D * paperVis), layer: .baseChrome)
                let causticR = activeOrbR * 0.44
                let causticRect = CGRect(
                    x: CGFloat(orbCenter.x - causticR + 10.0 * t3D),
                    y: CGFloat(orbCenter.y - causticR + 15.0 * t3D),
                    width: CGFloat(causticR * 2),
                    height: CGFloat(causticR * 2)
                )
                let causticCol = ctx.palette.isLight
                    ? SIMD4<Float>(1.0, 0.96, 0.84, 0.52 * t3D * paperVis)
                    : SIMD4<Float>(0.55, 0.82, 1.0, 0.34 * t3D * paperVis)
                ctx.addSoftShadow(causticRect, radiusPt: causticR, sigmaPt: 12, offsetYPt: 0, color: causticCol, layer: .baseChrome)
            } else if flatOrbVis > 0.01 {
                ctx.addSoftShadow(orbRect, radiusPt: projOrbR, sigmaPt: 26, offsetYPt: 14, color: SIMD4<Float>(0, 0, 0, (ctx.palette.isLight ? 0.18 : 0.44) * flatOrbVis), layer: .cards)
            }
            // Original flat 2D Reflow orb (420v procedural video + Apple Liquid Glass lens), seamlessly morphing into 3D crystal sphere!
            if flatOrbVis > 0.01 {
                ctx.addCard(
                    orbRect,
                    radiusPt: projOrbR,
                    border: SIMD4<Float>(1, 1, 1, 0.36 * flatOrbVis),
                    borderWidthPt: 0.9,
                    shadowStrength: 0.35 * flatOrbVis,
                    videoFrame: orbVideoFrame,
                    proceduralSeed: orbVideoFrame == nil ? (6.35 / 13.7) : nil,
                    opacity: (ctx.palette.isLight ? 0.38 : 0.54) * flatOrbVis,
                    clipPt: orbClip,
                    layer: .cards
                )
                ctx.addLiquidGlass(
                    orbRect,
                    radiusPt: projOrbR,
                    tint: ctx.palette.isLight ? SIMD4<Float>(0.97, 0.98, 1.0, 0.14) : SIMD4<Float>(0.16, 0.22, 0.36, 0.14),
                    border: SIMD4<Float>(1, 1, 1, 0.42),
                    borderWidthPt: 1.0,
                    strength: 1.0,
                    opacity: flatOrbVis,
                    clipPt: orbClip,
                    layer: .glassChrome
                )
            }
            if effective3D > 0.01 {
                ctx.addCrystalSphere3D(
                    orbRect,
                    morph3D: effective3D,
                    orbitYaw: activeStage3D.yawRad,
                    orbitPitch: activeStage3D.pitchRad,
                    isHovered: hoveredID == "lab10_reflow_orb",
                    opacity: effective3D,
                    clipPt: orbClip,
                    layer: .glassChrome
                )
            }
        } else {
            ctx.addLiquidGlass(orbRect, radiusPt: projOrbR, tint: SIMD4<Float>(0.97, 0.98, 1.0, 0.14), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.0, strength: 1.0, clipPt: orbClip, layer: .glassChrome)
        }
        // Flat 2D mode shows crisp hand.draw cue; 3D / AR gently fades it when idle so the ray-traced crystal sphere shines!
        let iconAlpha: Float = is1984Orb ? 1.0 : ((hoveredID == "lab10_reflow_orb" || isDraggingOrb) ? max(0.55, 0.85 * (1.0 - 0.35 * effective3D)) : max(0.14, 0.85 * (1.0 - 0.82 * effective3D)))
        ctx.drawSymbol("hand.draw", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY), pointSize: isCompactHeader ? 13 : 16, role: .medium, color: is1984Orb ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(1, 1, 1, iconAlpha), clipPt: orbClip, layer: .glassChrome)
        ctx.registerHit(HitRegion(id: "lab10_reflow_orb", rectPt: orbRect, clipRectPt: orbClip, zOrder: 10, role: .button, label: "Draggable Glass Sphere"))
    }

    // MARK: - Sub-Mode B: Ghost-Click & 3D X-Ray Agent Debugger

    private func buildGhostClickXRay(ctx: RenderContext, bar: CGRect, stage: CGRect, hoveredID: String?) {
        let xrayBtn = CGRect(x: bar.maxX - 426, y: bar.minY + 4, width: 136, height: 30)
        let probeBtn = CGRect(x: bar.maxX - 282, y: bar.minY + 4, width: 138, height: 30)
        let fixBtn = CGRect(x: bar.maxX - 136, y: bar.minY + 4, width: 136, height: 30)

        ctx.button(id: "lab10_toggle_xray", rect: xrayBtn, label: xraySpring.target > 0.5 ? "Flatten Layers" : "Explode 3D X-Ray", symbol: "square.3.layers.3d", style: xraySpring.target > 0.5 ? .accent : .subtle, isSelected: xraySpring.target > 0.5, isHovered: hoveredID == "lab10_toggle_xray", fontSizePt: 11.5, radiusPt: 15, zOrder: 50)
        ctx.button(id: "lab10_run_ghost", rect: probeBtn, label: "Run Ghost Click", symbol: "cursorarrow.click.2", style: .primary, isHovered: hoveredID == "lab10_run_ghost", fontSizePt: 11.5, radiusPt: 15, zOrder: 50)
        ctx.button(id: "lab10_toggle_fix", rect: fixBtn, label: blockerBugEnabled ? "Apply Fix" : "Inject Bug Again", symbol: blockerBugEnabled ? "wrench.and.screwdriver.fill" : "ladybug.fill", style: blockerBugEnabled ? .accent : .subtle, isHovered: hoveredID == "lab10_toggle_fix", fontSizePt: 11.5, radiusPt: 15, zOrder: 50)

        let leftW = stage.width * 0.56
        let leftArea = CGRect(x: stage.minX, y: stage.minY, width: leftW - 12, height: stage.height)
        let rightArea = CGRect(x: stage.minX + leftW + 4, y: stage.minY, width: stage.width - leftW - 4, height: stage.height)

        let explode = max(0, min(1, xraySpring.position))

        // Helper offsetting each Z-plane diagonally in pseudo-isometric 3D when X-Ray is exploded!
        func layerOffset(_ depth: Float) -> CGPoint {
            CGPoint(x: CGFloat((depth - 1.2) * 38.0 * explode), y: CGFloat((depth - 1.2) * -42.0 * explode))
        }

        let baseCard = CGRect(x: leftArea.midX - 185, y: leftArea.midY - 120, width: 370, height: 240)

        // Depth 0: Backdrop / Window Plane (place label at bottom-left so it NEVER collides with Z=1 card top-left!)
        let d0 = layerOffset(0)
        let plane0 = baseCard.insetBy(dx: -24, dy: -24).offsetBy(dx: d0.x, dy: d0.y)
        ctx.addRect(plane0, radiusPt: 20, fill: SIMD4<Float>(0.10, 0.14, 0.24, 0.55), border: SIMD4<Float>(0.28, 0.64, 1.0, 0.35 + 0.4 * explode), borderWidthPt: 1.0)
        if explode > 0.2 {
            ctx.drawText("Z=0 · Window Backdrop", xPt: Float(plane0.minX + 14), yPt: Float(plane0.maxY - 22), role: .monoMedium, sizePt: 10.5, color: ctx.palette.accent, opacity: explode)
        }

        // Depth 1: Checkout Card Surface + Target `checkout.submit` Button
        let d1 = layerOffset(1)
        let card1 = baseCard.offsetBy(dx: d1.x, dy: d1.y)
        ctx.addSoftShadow(card1, radiusPt: 16, sigmaPt: 18, offsetYPt: 10, color: SIMD4<Float>(0, 0, 0, 0.34))
        ctx.addRect(card1, radiusPt: 16, fill: ctx.palette.surfaceElevated, border: ctx.palette.borderStrong, borderWidthPt: 1.0)
        ctx.drawText("Z=1 · Checkout Card", xPt: Float(card1.minX + 16), yPt: Float(card1.minY + 14), role: .semibold, sizePt: 13.5, color: ctx.palette.textPrimary)
        ctx.drawText("Pro Plan · Display P3 Native Metal License", xPt: Float(card1.minX + 16), yPt: Float(card1.minY + 38), role: .regular, sizePt: 12, color: ctx.palette.textSecondary)
        ctx.drawText("$49 / year", xPt: Float(card1.minX + 16), yPt: Float(card1.minY + 62), role: .bold, sizePt: 22, color: ctx.palette.textPrimary)

        let submitBtn = CGRect(x: card1.minX + 16, y: card1.maxY - 54, width: card1.width - 32, height: 38)
        ctx.button(id: "checkout.submit", rect: submitBtn, label: checkoutSuccessCount > 0 ? "Checkout Succeeded (#\(checkoutSuccessCount))!" : "Complete Checkout", symbol: checkoutSuccessCount > 0 ? "checkmark.circle.fill" : "creditcard.fill", style: checkoutSuccessCount > 0 ? .accent : .primary, isHovered: hoveredID == "checkout.submit", fontSizePt: 13, radiusPt: 10, zOrder: 15)

        // Depth 2: The Invisible Overlapping Blocker Bug + dashed Z-axis projection rails linking hit box -> exploded layer!
        if blockerBugEnabled {
            let d2 = layerOffset(2.5)
            let hitBlockerRect = CGRect(x: card1.minX + 8, y: card1.maxY - 68, width: card1.width - 16, height: 60)
            let blockerRect = hitBlockerRect.offsetBy(dx: d2.x - d1.x, dy: d2.y - d1.y)

            // Draw subtle dashed Z-projection rails & hit-box footprint so occlusion geometry reads instantaneously!
            if explode > 0.15 {
                let railCol = SIMD4<Float>(0.98, 0.34, 0.42, 0.48 * explode)
                ctx.addRect(hitBlockerRect, radiusPt: 10, fill: SIMD4<Float>(0.98, 0.24, 0.32, 0.06 * explode), border: railCol, borderWidthPt: 1.0, layer: .cardOverlays)
                let corners: [(CGPoint, CGPoint)] = [
                    (CGPoint(x: hitBlockerRect.minX, y: hitBlockerRect.minY), CGPoint(x: blockerRect.minX, y: blockerRect.minY)),
                    (CGPoint(x: hitBlockerRect.maxX, y: hitBlockerRect.minY), CGPoint(x: blockerRect.maxX, y: blockerRect.minY)),
                    (CGPoint(x: hitBlockerRect.minX, y: hitBlockerRect.maxY), CGPoint(x: blockerRect.minX, y: blockerRect.maxY)),
                    (CGPoint(x: hitBlockerRect.maxX, y: hitBlockerRect.maxY), CGPoint(x: blockerRect.maxX, y: blockerRect.maxY))
                ]
                for (p0, p1) in corners {
                    let dots = 7
                    for step in 1..<dots {
                        let t = CGFloat(step) / CGFloat(dots)
                        let px = p0.x + (p1.x - p0.x) * t
                        let py = p0.y + (p1.y - p0.y) * t
                        ctx.addRect(CGRect(x: px - 1.5, y: py - 1.5, width: 3, height: 3), radiusPt: 1.5, fill: railCol, layer: .cardOverlays)
                    }
                }
                // Click ray from actual probe point up to exploded blocker layer
                let probeP0 = CGPoint(x: submitBtn.midX, y: submitBtn.midY)
                let probeP1 = CGPoint(x: submitBtn.midX + (d2.x - d1.x), y: submitBtn.midY + (d2.y - d1.y))
                for step in 1..<9 {
                    let t = CGFloat(step) / 9.0
                    let px = probeP0.x + (probeP1.x - probeP0.x) * t
                    let py = probeP0.y + (probeP1.y - probeP0.y) * t
                    ctx.addRect(CGRect(x: px - 2, y: py - 2, width: 4, height: 4), radiusPt: 2, fill: SIMD4<Float>(1.0, 0.36, 0.42, 0.85 * explode), layer: .overlay)
                }
            }

            let crimson = SIMD4<Float>(0.98, 0.24, 0.32, 0.24 * explode + 0.02)
            let crimsonBorder = SIMD4<Float>(0.98, 0.30, 0.38, 0.90 * explode + 0.04)
            ctx.addRect(blockerRect, radiusPt: 12, fill: crimson, border: crimsonBorder, borderWidthPt: 1.5, layer: .cardOverlays)
            if explode > 0.15 {
                ctx.drawText("Z=40 · INVISIBLE BLOCKER: overlay.staleSpinnerBlocker", xPt: Float(blockerRect.minX + 10), yPt: Float(blockerRect.minY + 20), role: .monoMedium, sizePt: 10.5, color: ctx.palette.danger, opacity: explode, layer: .cardOverlays)
            }
            ctx.registerHit(HitRegion(id: "overlay.staleSpinnerBlocker", rectPt: hitBlockerRect, zOrder: 40, role: .group, label: "Stale Spinner Blocker"))
        }

        // Run the REAL ZeroKit hit-test diagnostic over `ctx.currentHitRegions`, caching JSON only on change
        let probePt = CGPoint(x: submitBtn.midX, y: submitBtn.midY)
        let liveDiag = RenderScene.diagnoseClick(in: ctx.currentHitRegions, at: probePt, intendedTargetID: "checkout.submit")
        lastDiagnostic = liveDiag
        let diagKey = "\(liveDiag.reachable)|\(liveDiag.reason)|\(liveDiag.interceptedBy ?? "")|\(liveDiag.pointPt)|\(liveDiag.candidateCount)"
        if diagKey != lastDiagnosticKey {
            lastDiagnosticKey = diagKey
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(liveDiag), let str = String(data: data, encoding: .utf8) {
                lastDiagnosticJSON = str
            }
        }

        // Red/Green Ghost Cursor reticle directly over the target point
        let cursorCol = liveDiag.reachable ? ctx.palette.good : ctx.palette.danger
        let ringSize = CGFloat(24 + ghostClickPulse * 18)
        let ringRect = CGRect(x: probePt.x - ringSize * 0.5, y: probePt.y - ringSize * 0.5, width: ringSize, height: ringSize)
        ctx.addRect(ringRect, radiusPt: Float(ringSize * 0.5), fill: SIMD4<Float>(cursorCol.x, cursorCol.y, cursorCol.z, 0.18), border: cursorCol, borderWidthPt: 2.0, layer: .overlay)
        ctx.drawSymbol("scope", centerXPt: Float(probePt.x), centerYPt: Float(probePt.y), pointSize: 13, role: .bold, color: cursorCol, layer: .overlay)

        // Right Panel: Live Agent Ghost-Click Diagnostic JSON
        ctx.addRect(rightArea, radiusPt: 16, fill: ctx.palette.surface, border: ctx.palette.borderStrong, borderWidthPt: 0.75)
        ctx.drawSymbol(liveDiag.reachable ? "checkmark.shield.fill" : "exclamationmark.triangle.fill", centerXPt: Float(rightArea.minX + 24), centerYPt: Float(rightArea.minY + 24), pointSize: 16, role: .semibold, color: cursorCol)
        ctx.drawText(liveDiag.reachable ? "Ghost Click: REACHABLE" : "Ghost Click: INTERCEPTED!", xPt: Float(rightArea.minX + 42), yPt: Float(rightArea.minY + 15), role: .semibold, sizePt: 14, color: cursorCol)
        let descWrapped = ctx.atlas.wrapLines(
            text: "Deterministic hit-test diagnostics explain why a click was intercepted — no screenshot guessing.",
            role: .regular, sizePt: 11.5, maxWidthPt: rightArea.width - 32, maxLines: 2
        )
        for (li, wl) in descWrapped.enumerated() {
            ctx.drawText(wl.text, xPt: Float(rightArea.minX + 16), yPt: Float(rightArea.minY + 42) + Float(li) * 16.0, role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary)
        }

        let jsonRect = CGRect(x: rightArea.minX + 16, y: rightArea.minY + 86, width: rightArea.width - 32, height: max(120, rightArea.height - 104))
        ctx.addRect(jsonRect, radiusPt: 12, fill: SIMD4<Float>(0.02, 0.025, 0.036, ctx.palette.isLight ? 0.06 : 0.72), border: ctx.palette.border, borderWidthPt: 0.75)
        let lines = lastDiagnosticJSON.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for (i, line) in lines.enumerated() {
            let y = Float(jsonRect.minY + 12) + Float(i) * 18.0
            if y + 18 > Float(jsonRect.maxY) { break }
            let col = line.contains("\"interceptedBy\"") || line.contains("\"higherZOrder\"") ? ctx.palette.danger
                : (line.contains("\"reachable\" : true") ? ctx.palette.good : ctx.palette.textPrimary)
            ctx.drawText(line, xPt: Float(jsonRect.minX + 12), yPt: y, role: .monoMedium, sizePt: 11.5, color: col, maxWidthPt: jsonRect.width - 24, clipPt: jsonRect)
        }
    }

    public func handleAction(id: String) -> Bool {
        if id.hasPrefix("lab10_sub_") {
            let raw = String(id.dropFirst("lab10_sub_".count))
            if let m = SubMode(rawValue: raw) { subMode = m; return true }
        }
        switch id {
        case "lab10_toggle_bounce":
            autoBounce.toggle()
            if autoBounce && length(orbVel) < 40 { orbVel = SIMD2<Float>(175, 115) }
            return true
        case "lab10_toggle_3d":
            set3DMode(!is3DMode)
            return true
        case "lab10_toggle_ar":
            setARMode(!isARMode)
            return true
        case "lab10_reflow_editor":
            isTextFocused = true
            return true
        case "lab10_reflow_orb":
            autoBounce.toggle()
            if autoBounce && length(orbVel) < 40 { orbVel = SIMD2<Float>(175, 115) }
            return true
        case "lab10_toggle_xray":
            xraySpring.animate(to: xraySpring.target > 0.5 ? 0.0 : 1.0)
            return true
        case "lab10_run_ghost":
            ghostClickPulse = 1.0
            return true
        case "lab10_toggle_fix":
            blockerBugEnabled.toggle()
            ghostClickPulse = 1.0
            return true
        case "checkout.submit":
            checkoutSuccessCount += 1
            ghostClickPulse = 1.0
            return true
        default:
            return false
        }
    }

    public func isNearOrb(pointPt: CGPoint) -> Bool {
        guard subMode == .livingText else { return false }
        let c = (activeStage3D.amount > 0.001) ? lastProjectedOrbCenterPt : CGPoint(x: CGFloat(orbCenter.x), y: CGFloat(orbCenter.y))
        let r = (activeStage3D.amount > 0.001) ? lastProjectedOrbRadiusPt : orbRadius
        return hypot(Float(pointPt.x - c.x), Float(pointPt.y - c.y)) <= r + 10
    }

    public func activeTextInputContext(atlas: GlyphAtlas?) -> ActiveTextInputContext? {
        guard subMode == .livingText, isTextFocused, let atlas = atlas else { return nil }
        let layout = TextEditorLayout.compute(
            text: textEditor.text,
            atlas: atlas,
            role: .serifMedium,
            fontSizePt: lastFontSizePt,
            lineHeightPt: lastLineHeightPt,
            maxWidthPt: max(120, Float(textStageRect.width) * 0.45),
            multiline: true
        )
        return ActiveTextInputContext(id: "lab10_reflow_editor", rectPt: textStageRect, layout: layout, multiline: true)
    }

    public func selectedText() -> String {
        textEditor.selectedText
    }

    public func selectionAnchorRect(atlas: GlyphAtlas?) -> CGRect? {
        guard let atlas = atlas else { return nil }
        let sel = textEditor.selectionUTF16
        let targetOff = sel.lowerBound
        for sp in laidOutSpans {
            if targetOff >= sp.utf16Start && targetOff <= sp.utf16End + 1 {
                let ns = sp.text as NSString
                let local = max(0, min(ns.length, targetOff - sp.utf16Start))
                let px = sp.xPt + (local > 0 ? Float(atlas.measureWidth(text: ns.substring(to: local), role: .serifMedium, sizePt: sp.fontSizePt)) : 0)
                let screenPt = activeStage3D.project(pagePt: CGPoint(x: CGFloat(px), y: CGFloat(sp.yPt))).screenPt
                return CGRect(x: screenPt.x, y: screenPt.y, width: 24, height: CGFloat(sp.lineHeightPt))
            }
        }
        return nil
    }

    public func selectWordAt(_ pointPt: CGPoint, atlas: GlyphAtlas?) -> (word: String, rectPt: CGRect)? {
        let pagePt = activeStage3D.unproject(screenPt: pointPt, liftZPt: 0)
        guard let atlas = atlas, let off = utf16Offset(at: pagePt, atlas: atlas) else { return nil }
        isTextFocused = true
        textEditor.selectWord(atUTF16: off)
        let word = textEditor.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return nil }
        let r = selectionAnchorRect(atlas: atlas) ?? CGRect(x: pointPt.x, y: pointPt.y, width: 24, height: CGFloat(lastLineHeightPt))
        return (word, r)
    }

    private func utf16Offset(at pointPt: CGPoint, atlas: GlyphAtlas) -> Int? {
        guard !laidOutSpans.isEmpty else { return nil }
        let px = Float(pointPt.x)
        let py = Float(pointPt.y)
        var bestSpan: ReflowSpan? = nil
        var bestDist: Float = .greatestFiniteMagnitude
        for sp in laidOutSpans {
            let cy = sp.yPt + sp.lineHeightPt * 0.5
            let dy = abs(py - cy)
            let dx: Float
            if px < sp.xPt { dx = sp.xPt - px }
            else if px > sp.xPt + sp.widthPt { dx = px - (sp.xPt + sp.widthPt) }
            else { dx = 0 }
            let d = dy * 2.5 + dx
            if d < bestDist {
                bestDist = d
                bestSpan = sp
            }
        }
        guard let sp = bestSpan else { return nil }
        let relX = max(0, px - sp.xPt)
        let ns = sp.text as NSString
        var bestIdx = 0
        var prevW: Float = 0
        for i in 1...ns.length {
            let w = Float(atlas.measureWidth(text: ns.substring(to: i), role: .serifMedium, sizePt: sp.fontSizePt))
            if relX < (prevW + w) * 0.5 {
                bestIdx = i - 1
                return sp.utf16Start + bestIdx
            }
            prevW = w
            bestIdx = i
        }
        return sp.utf16Start + bestIdx
    }

    public func handlePointerDown(pointPt: CGPoint, clickCount: Int = 1, atlas: GlyphAtlas? = nil) -> Bool {
        guard subMode == .livingText else {
            isTextFocused = false
            return false
        }
        if isNearOrb(pointPt: pointPt) {
            autoBounce = false
            isDraggingOrb = true
            isDraggingTextSelection = false
            orbVel = .zero
            let orbLiftZ = 2.0 * activeStage3D.amount
            lastDragPagePt = activeStage3D.unproject(screenPt: pointPt, liftZPt: orbLiftZ)
            lastDragTime = CACurrentMediaTime()
            return true
        }
        let pagePt = activeStage3D.unproject(screenPt: pointPt, liftZPt: 0)
        guard textStageRect.contains(pagePt) else {
            isTextFocused = false
            return false
        }
        // Clicked on the live editorial text (2D or 3D tilted open book!) -> focus & place caret / select word / select paragraph!
        if let atlas = atlas, let off = utf16Offset(at: pagePt, atlas: atlas) {
            isTextFocused = true
            isDraggingOrb = false
            isDraggingTextSelection = true
            if clickCount >= 3 {
                // Select entire paragraph
                let ns = textEditor.text as NSString
                var s = off
                while s > 0 && ns.character(at: s - 1) != 0x0A { s -= 1 }
                var e = off
                while e < ns.length && ns.character(at: e) != 0x0A { e += 1 }
                textEditor.setSelection(utf16Range: s..<e, anchor: s)
            } else if clickCount == 2 {
                textEditor.selectWord(atUTF16: off)
            } else {
                textEditor.setSelection(utf16Range: off..<off, anchor: off)
            }
            return true
        }
        return false
    }

    public func handlePointerDrag(pointPt: CGPoint, atlas: GlyphAtlas? = nil) {
        if isDraggingOrb {
            let now = CACurrentMediaTime()
            let dt = Float(max(0.004, now - lastDragTime))
            let orbLiftZ = 2.0 * activeStage3D.amount
            let pagePt = activeStage3D.unproject(screenPt: pointPt, liftZPt: orbLiftZ)
            let dx = Float(pagePt.x - lastDragPagePt.x)
            let dy = Float(pagePt.y - lastDragPagePt.y)
            orbCenter.x += dx
            orbCenter.y += dy
            orbVel = orbVel * 0.45 + SIMD2<Float>(dx / dt, dy / dt) * 0.55
            lastDragPagePt = pagePt
            lastDragTime = now
            return
        }
        if isDraggingTextSelection, let atlas = atlas {
            let pagePt = activeStage3D.unproject(screenPt: pointPt, liftZPt: 0)
            if let off = utf16Offset(at: pagePt, atlas: atlas) {
                let anchor = textEditor.selectionAnchorUTF16
                textEditor.setSelection(utf16Range: min(anchor, off)..<max(anchor, off), anchor: anchor)
            }
        }
    }

    public func handlePointerUp() {
        isDraggingOrb = false
        isDraggingTextSelection = false
    }
}
