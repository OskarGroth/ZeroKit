import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Chrome Component: Authentic macOS 27.2 Liquid Glass Floating Tab Bar.
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app (`zerokit add tab-bar`)
/// and customize freely.
/// Calibrated 1:1 against live macOS 27 WindowServer Light & Dark captures across active, hovered,
/// pressed, keyboard-focused, and inactive window (`!ctx.isWindowKey`) states.
public final class LiquidGlassTabBar {
    public struct Tab: Equatable, Sendable {
        public let id: String
        public let title: String
        public let symbol: String?

        public init(id: String, title: String, symbol: String? = nil) {
            self.id = id
            self.title = title
            self.symbol = symbol
        }
    }

    public var tabs: [Tab]
    public var selectedID: String
    private let morph = MorphGroup(response: 0.22, dampingFraction: 0.86)
    private var liftSpring = Spring1D.apple(response: 0.18, dampingFraction: 0.84, initial: 0, epsilon: 0.003)
    private var stretchSpring = Spring1D.apple(response: 0.24, dampingFraction: 0.68, initial: 0, epsilon: 0.002)
    private var isScrubbing: Bool = false
    private var isDraggingScrub: Bool = false
    private var scrubCenterX: CGFloat? = nil
    private var scrubOverscrollPt: CGFloat = 0
    private var scrubStartPt: CGPoint = .zero
    private var scrubLastX: CGFloat = 0
    private var scrubLastTime: Double = 0
    private var scrubVelocity: Float = 0
    private var scrubPressedID: String? = nil
    private var selectedIDBeforeScrub: String? = nil
    private var lastTrackRect: CGRect = .zero
    private var lastSegRects: [CGRect] = []

    /// `true` while a pointer/touch press or drag-scrub gesture is active on the tab bar.
    public var isInteracting: Bool { isScrubbing }

    public init(tabs: [Tab], selectedID: String? = nil) {
        self.tabs = tabs
        self.selectedID = selectedID ?? tabs.first?.id ?? ""
    }

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var active = morph.step(dt: dt, reduceMotion: reduceMotion)
        if reduceMotion {
            liftSpring.snap(to: liftSpring.target)
            stretchSpring.snap(to: 0)
            scrubVelocity = 0
        } else {
            let safeDt = max(0, min(0.05, dt.isFinite ? dt : 0))
            if isDraggingScrub && abs(scrubVelocity) > 0.5 {
                let elapsed = ProcessInfo.processInfo.systemUptime - scrubLastTime
                if elapsed > 0.032 {
                    scrubVelocity *= exp(-safeDt * 18.0)
                    if abs(scrubVelocity) < 0.5 { scrubVelocity = 0 }
                    stretchSpring.animate(to: min(1.0, abs(scrubVelocity) / 900.0) * 0.14)
                }
            }
            if liftSpring.step(dt: dt) { active = true }
            if stretchSpring.step(dt: dt) { active = true }
        }
        return active
    }

    /// Begins a pointer/touch press or drag-scrub session on the tab bar.
    /// Returns `true` if `pointPt` hit the tab bar (claim in `handlePointerDown` / `handleTouchBegan`
    /// so dragging glides the lifted Liquid Glass lens across tabs).
    @discardableResult
    public func handlePointerDown(
        at pointPt: CGPoint,
        clipPt: CGRect? = nil,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard !tabs.isEmpty, lastSegRects.count == tabs.count, !lastTrackRect.isEmpty else { return false }
        var hitTrack = lastTrackRect
        if let clipPt { hitTrack = hitTrack.intersection(clipPt) }
        guard !hitTrack.isNull, !hitTrack.isEmpty, hitTrack.contains(pointPt) else { return false }
        var hitIdx: Int? = nil
        for (i, r) in lastSegRects.enumerated() where r.contains(pointPt) {
            hitIdx = i
            break
        }
        if hitIdx == nil {
            var bestDist = CGFloat.greatestFiniteMagnitude
            for (i, r) in lastSegRects.enumerated() {
                let d = abs(pointPt.x - r.midX)
                if d < bestDist { bestDist = d; hitIdx = i }
            }
        }
        guard let idx = hitIdx else { return false }
        if !isScrubbing {
            selectedIDBeforeScrub = selectedID
        }
        isScrubbing = true
        isDraggingScrub = false
        scrubPressedID = tabs[idx].id
        scrubCenterX = nil
        scrubOverscrollPt = 0
        scrubVelocity = 0
        scrubStartPt = pointPt
        scrubLastX = pointPt.x
        scrubLastTime = now
        return true
    }

    /// Glides the lifted Liquid Glass lens horizontally across tabs while dragging, with soft rubber-band
    /// overscroll at the ends and velocity-driven droplet elongation.
    public func handlePointerDrag(
        to pointPt: CGPoint,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) {
        guard isScrubbing, pointPt.x.isFinite, lastSegRects.count == tabs.count, !lastSegRects.isEmpty else { return }
        if !isDraggingScrub && abs(pointPt.x - scrubStartPt.x) >= 3.0 {
            isDraggingScrub = true
        }
        let dt = max(0.004, now - scrubLastTime)
        let instVel = Float((pointPt.x - scrubLastX) / CGFloat(dt))
        let clampedVel = max(-2400, min(2400, instVel.isFinite ? instVel : 0))
        scrubVelocity = scrubVelocity * 0.45 + clampedVel * 0.55
        scrubLastX = pointPt.x
        scrubLastTime = now

        guard isDraggingScrub else { return }
        let minCenter = lastSegRects.map(\.midX).min() ?? lastTrackRect.minX
        let maxCenter = lastSegRects.map(\.midX).max() ?? lastTrackRect.maxX
        let clampedCenter: CGFloat
        if pointPt.x < minCenter {
            let d = minCenter - pointPt.x
            scrubOverscrollPt = -10.0 * (1.0 - exp(-d / 28.0))
            clampedCenter = minCenter
        } else if pointPt.x > maxCenter {
            let d = pointPt.x - maxCenter
            scrubOverscrollPt = 10.0 * (1.0 - exp(-d / 28.0))
            clampedCenter = maxCenter
        } else {
            scrubOverscrollPt = 0
            clampedCenter = pointPt.x
        }
        scrubCenterX = clampedCenter + scrubOverscrollPt

        var bestIdx = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (i, r) in lastSegRects.enumerated() {
            let d = abs(pointPt.x - r.midX)
            if d < bestDist { bestDist = d; bestIdx = i }
        }
        if tabs.indices.contains(bestIdx) {
            selectedID = tabs[bestIdx].id
        }
    }

    /// Commits or cancels an active press/scrub gesture. Returns `true` when `selectedID` changed.
    @discardableResult
    public func handlePointerUp(at pointPt: CGPoint? = nil, cancelled: Bool = false) -> Bool {
        guard isScrubbing else { return false }
        let wasDragging = isDraggingScrub
        let prevID = selectedIDBeforeScrub ?? selectedID
        let tapID = scrubPressedID
        isScrubbing = false
        isDraggingScrub = false
        scrubCenterX = nil
        scrubOverscrollPt = 0
        scrubVelocity = 0
        scrubPressedID = nil
        selectedIDBeforeScrub = nil
        if cancelled {
            let changed = (selectedID != prevID)
            selectedID = prevID
            return changed
        }
        if !wasDragging, let tapID {
            var releasedInside = true
            if let pt = pointPt, lastSegRects.count == tabs.count,
               let idx = tabs.firstIndex(where: { $0.id == tapID }) {
                releasedInside = lastSegRects[idx].insetBy(dx: -6, dy: -8).contains(pt)
            }
            if releasedInside {
                selectedID = tapID
            }
        }
        return selectedID != prevID
    }

    /// Cancels an active press/scrub gesture on `Escape` (keyCode 53), rolling back to the pre-drag tab.
    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        if event.keyCode == 53 && isScrubbing {
            _ = handlePointerUp(cancelled: true)
            return true
        }
        return false
    }

    /// Draws the centered floating Liquid Glass tab bar and returns its outer frame in points.
    @discardableResult
    public func draw(
        into ctx: RenderContext,
        centerXPt: CGFloat,
        topYPt: CGFloat = 12,
        hoveredID: String?,
        focusedID: String?,
        pressedID: String? = nil,
        reduceMotion: Bool = false,
        clipPt: CGRect? = nil
    ) -> CGRect {
        guard !tabs.isEmpty else {
            lastTrackRect = .zero
            lastSegRects = []
            return .zero
        }
        morph.beginFrame()

        let effectivePressedID = pressedID ?? ctx.pressedElementID
        let effReduceMotion = reduceMotion || ctx.reduceMotion
        let barH: CGFloat = 36
        let inset: CGFloat = 4.0
        let segH: CGFloat = barH - inset * 2
        let segR: Float = Float(segH * 0.5)
        let padX: CGFloat = 14
        let isLight = ctx.palette.isLight
        let isKey = ctx.isWindowKey
        let isFlatChrome = !isKey || ctx.reduceTransparency

        var widths: [CGFloat] = []
        widths.reserveCapacity(tabs.count)
        for tab in tabs {
            let textW = ctx.atlas.measureWidth(text: tab.title, role: .regular, sizePt: 13)
            let rawSymW = tab.symbol.map { ctx.measureSymbolSize($0, pointSize: 12.5, role: .regular).width } ?? 0
            let symW: CGFloat = rawSymW > 0 ? (min(16, max(10, rawSymW)) + (tab.title.isEmpty ? 0 : 5)) : 0
            widths.append(ceil(max(56, textW + symW + padX * 2)))
        }
        let totalW = widths.reduce(0, +) + inset * 2
        let trackRect = CGRect(x: round(centerXPt - totalW * 0.5), y: topYPt, width: totalW, height: barH)
        lastTrackRect = trackRect

        let anyTabPressed = isKey && !isFlatChrome && !ctx.suppressesGlassLiftLens && (
            isScrubbing || tabs.contains(where: { "tab.\($0.id)" == effectivePressedID })
        )
        let targetLift: Float = anyTabPressed ? 1.0 : 0.0
        if effReduceMotion {
            liftSpring.snap(to: targetLift)
            stretchSpring.snap(to: 0)
        } else {
            liftSpring.animate(to: targetLift)
            let speed = isDraggingScrub ? min(1.0, abs(scrubVelocity) / 900.0) : 0.0
            stretchSpring.animate(to: speed * 0.14)
        }
        let lift = (!isFlatChrome && !ctx.suppressesGlassLiftLens) ? max(0, min(1, liftSpring.position)) : 0
        let stretchMag = (!effReduceMotion && lift > 0.01) ? max(-0.08, min(0.18, stretchSpring.position)) : 0
        let stretch = SIMD2<Float>(1.0 + stretchMag, max(0.86, 1.0 - stretchMag * 0.42))

        // Live macOS 27.0.1 outer bar stays rock-steady at 36pt while `LiftLayer` overflows it by +3.84pt X / +2.28pt Y.
        let outerRect = trackRect
        let outerR = Float(outerRect.height * 0.5)

        // Outer macOS 27 Liquid Glass track capsule (flattens cleanly when !isWindowKey or Reduce Transparency).
        if isFlatChrome {
            let flatFill = isLight
                ? SIMD4<Float>(0.941, 0.941, 0.941, 1.0)
                : SIMD4<Float>(0.196, 0.196, 0.196, 1.0)
            let flatBorder = ctx.increaseContrast
                ? ctx.palette.borderStrong
                : (isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(0, 0, 0, 0.24))
            ctx.addRect(outerRect, radiusPt: outerR, fill: flatFill, border: flatBorder, borderWidthPt: ctx.increaseContrast ? 1.0 : 0.5, clipPt: clipPt, layer: .glassChrome)
        } else {
            ctx.addSoftShadow(
                outerRect,
                radiusPt: outerR,
                sigmaPt: 4.5,
                offsetYPt: 6.5,
                color: SIMD4(0, 0, 0, isLight ? 0.022 : 0.060),
                occluderOpaque: true,
                clipPt: clipPt,
                layer: .glassChrome
            )
            ctx.addLiquidGlass(
                outerRect,
                radiusPt: outerR,
                border: ctx.increaseContrast ? ctx.palette.borderStrong : .zero,
                borderWidthPt: ctx.increaseContrast ? 1.0 : 0.0,
                strength: ctx.themeGlassStrength(1.0),
                clipPt: clipPt,
                layer: .glassChrome
            )
        }

        // Compute segment rects (mirrored right-to-left in RTL so logical order matches FocusCoordinator horizontal roving).
        // On press-and-hold of an unselected tab, immediately glide the lifted lens under the cursor (1:1 macOS 27.0.1).
        let hitPressedTabID = effectivePressedID.flatMap { pid in
            tabs.first(where: { "tab.\($0.id)" == pid })?.id
        }
        let visualTabID = (isScrubbing && !isDraggingScrub)
            ? (scrubPressedID ?? selectedID)
            : (!isScrubbing ? (hitPressedTabID ?? selectedID) : selectedID)
        var segRects: [CGRect] = []
        segRects.reserveCapacity(tabs.count)
        var x = ctx.isRTL ? (trackRect.maxX - inset) : (trackRect.minX + inset)
        var activeTarget: CGRect?
        var activeHitID: String?
        for (i, tab) in tabs.enumerated() {
            let segX = ctx.isRTL ? (x - widths[i]) : x
            let r = CGRect(x: segX, y: trackRect.minY + inset, width: widths[i], height: segH)
            segRects.append(r)
            if tab.id == visualTabID {
                activeTarget = r
                activeHitID = "tab.\(tab.id)"
            }
            if ctx.isRTL { x -= widths[i] } else { x += widths[i] }
        }
        lastSegRects = segRects

        // Borderless macOS 27 selected pill (exact Light L=230 / Dark L=80 active; Light L=220 / Dark L=70 inactive).
        var resolvedPillRect: CGRect? = nil
        if let target = activeTarget {
            let isSelPrs = isKey && (isScrubbing || effectivePressedID == activeHitID)
            let morphed = morph.resolve(id: "glass_tab_pill", targetRect: target, targetRadiusPt: segR, reduceMotion: effReduceMotion)
            let basePill: CGRect
            if let cx = scrubCenterX, isDraggingScrub {
                basePill = CGRect(x: cx - morphed.rect.width * 0.5, y: morphed.rect.minY, width: morphed.rect.width, height: morphed.rect.height)
            } else {
                basePill = morphed.rect
            }
            resolvedPillRect = basePill

            // Live macOS 27.0.1 fades the rest pill to 0.22 (0.09 dragging) in Dark Mode and fully clears dark tint in Light Mode.
            let restAlphaScale: Float = isFlatChrome ? 1.0 : (isLight ? (1.0 - lift) : (1.0 - lift * (isDraggingScrub ? 0.91 : 0.78)))
            if restAlphaScale > 0.01 {
                let pillFill: SIMD4<Float>
                if isFlatChrome {
                    if isKey && isSelPrs {
                        pillFill = isLight
                            ? SIMD4<Float>(0.81, 0.81, 0.81, 1.0)
                            : SIMD4<Float>(0.33, 0.33, 0.33, 1.0)
                    } else {
                        pillFill = isLight
                            ? SIMD4<Float>(0.863, 0.863, 0.863, 1.0)
                            : SIMD4<Float>(0.275, 0.275, 0.275, 1.0)
                    }
                } else if isLight {
                    pillFill = SIMD4<Float>(0, 0, 0, (isSelPrs ? 0.125 : 0.082) * restAlphaScale)
                } else {
                    pillFill = SIMD4<Float>(1, 1, 1, (isSelPrs ? 0.155 : 0.105) * restAlphaScale)
                }
                ctx.addRect(basePill, radiusPt: morphed.radiusPt, fill: pillFill, clipPt: clipPt, layer: .glassChrome)
            }
        }

        let glassPrimInk = ctx.glassInk(.primary)
        let glassUnselInk = glassPrimInk.withOpacity(0.84)
        for (i, tab) in tabs.enumerated() {
            let r = segRects[i]
            let hitID = "tab.\(tab.id)"
            let isSel = (tab.id == selectedID)
            let isHov = isKey && (hoveredID == hitID)
            let isPrs = isKey && (effectivePressedID == hitID)
            let isFoc = isKey && (focusedID == hitID)

            if !isSel && !isDraggingScrub && (isHov || isPrs) {
                let hFill = isLight
                    ? SIMD4<Float>(0, 0, 0, isPrs ? 0.085 : 0.042)
                    : SIMD4<Float>(1, 1, 1, isPrs ? 0.105 : 0.055)
                ctx.addRect(r, radiusPt: segR, fill: hFill, clipPt: clipPt, layer: .glassChrome)
            }
            if isFoc {
                let a = ctx.palette.accent
                ctx.addRect(r.insetBy(dx: -1.5, dy: -1.5), radiusPt: segR + 1.5, fill: .zero, border: SIMD4<Float>(a.x, a.y, a.z, isLight ? 0.50 : 0.46), borderWidthPt: 3.0, clipPt: clipPt, layer: .glassChrome)
            }

            let tabInk: Ink
            if !isKey {
                tabInk = .solid(isLight ? SIMD4<Float>(0, 0, 0, 0.36) : SIMD4<Float>(1, 1, 1, 0.38))
            } else if isFlatChrome {
                tabInk = .solid(isLight
                    ? SIMD4<Float>(0, 0, 0, (isSel || isHov) ? 0.90 : 0.86)
                    : SIMD4<Float>(1, 1, 1, (isSel || isHov) ? 0.94 : 0.86))
            } else {
                tabInk = (isSel || isHov) ? glassPrimInk : glassUnselInk
            }

            let hasTitle = !tab.title.isEmpty
            let textW = hasTitle ? ctx.atlas.measureWidth(text: tab.title, role: .regular, sizePt: 13) : 0
            let rawSymW = tab.symbol.map { ctx.measureSymbolSize($0, pointSize: 12.5, role: .regular).width } ?? 0
            let symW: CGFloat = rawSymW > 0 ? min(16, max(10, rawSymW)) : 0
            let symGap: CGFloat = (symW > 0 && hasTitle) ? 5.0 : 0
            let iconLeadW = symW + symGap
            let contentW = iconLeadW + textW
            let startX = r.midX - contentW * 0.5

            let symCenterX: CGFloat = ctx.isRTL
                ? (startX + textW + symGap + symW * 0.5)
                : (startX + symW * 0.5)
            let textX: CGFloat = ctx.isRTL ? startX : (startX + iconLeadW)

            if let sym = tab.symbol, symW > 0 {
                ctx.drawSymbol(sym, centerXPt: Float(symCenterX), centerYPt: Float(r.midY), pointSize: 12.5, role: .regular, ink: tabInk, clipPt: clipPt, layer: .glassChrome)
            }
            if hasTitle {
                let tabTextY = ctx.centeredTextOriginY(centerYPt: r.midY, role: .regular, sizePt: 13, applyTextScale: false)
                ctx.drawText(
                    tab.title,
                    xPt: Float(textX),
                    yPt: tabTextY,
                    role: .regular,
                    sizePt: 13,
                    ink: tabInk,
                    clipPt: clipPt,
                    layer: .glassChrome,
                    applyTextScale: false
                )
            }

            ctx.registerHit(HitRegion(
                id: hitID,
                rectPt: r,
                clipRectPt: clipPt,
                zOrder: 340,
                role: .tab,
                label: tab.title,
                isSelected: isSel,
                isFocused: isFoc,
                cursor: .pointingHand,
                suppressDefaultFocusRing: true,
                focusGroupID: "glass_tab_bar"
            ))
        }

        // Authentic macOS 27.0.1 lifted refractive `LiftLayer` selection lens:
        // overflows the outer 36pt bar by +2.3pt top/bottom (40.6pt tall) and +3.84pt left/right (`inset + 3.84pt` from `basePill`),
        // producing Apple's exact 6pt clear-glass cap moat while magnifying & refracting the parent bar and labels!
        if lift > 0.004, let basePill = resolvedPillRect {
            let expandX: CGFloat = (inset + 3.84) * CGFloat(lift)
            let expandY: CGFloat = (inset + 2.30) * CGFloat(lift)
            var lensRect = basePill.insetBy(dx: -expandX, dy: -expandY)
            if abs(stretch.x - 1.0) > 0.001 || abs(stretch.y - 1.0) > 0.001 {
                let nw = lensRect.width * CGFloat(stretch.x)
                let nh = lensRect.height * CGFloat(stretch.y)
                lensRect = CGRect(x: lensRect.midX - nw * 0.5, y: lensRect.midY - nh * 0.5, width: nw, height: nh)
            }
            ctx.addLiftLens(
                lensRect,
                radiusPt: Float(lensRect.height * 0.5),
                style: .selectionPill,
                lift: lift,
                clipPt: clipPt,
                layer: .glassChrome
            )
        }

        return trackRect
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        guard id.hasPrefix("tab.") else { return false }
        let key = String(id.dropFirst("tab.".count))
        guard tabs.contains(where: { $0.id == key }) else { return false }
        selectedID = key
        return true
    }
}
