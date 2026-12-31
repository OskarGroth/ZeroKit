import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Chrome Component: Native macOS 26/27 Unified Liquid Glass Window Toolbar.
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app (`zerokit add window-toolbar`)
/// and customize freely.
/// Empirically calibrated 1:1 against live macOS 27 WindowServer captures across Light Mode and Dark Mode
/// in all 5 states (resting, hovered, pressed, keyboard-focused, and inactive window `!ctx.isWindowKey`),
/// plus Reduce Transparency and Increase Contrast accessibility modes.
///
/// Features:
/// - Full 3-zone unified toolbar (`leadingGroups`, `center` gliding tab bar or window title, `trailingGroups`)
/// - Automatic macOS traffic-light clearance (`96 pt` default; set to `16 pt` on iOS / chromeless windows)
/// - Single-item circular/pill glass buttons and seamless multi-item grouped glass capsules
/// - 120 Hz `MorphGroup` spring-gliding borderless selection pill with `0 Hz` idle settle
/// - Deterministic overflow & finite-geometry clamping across arbitrary narrow/wide viewports
/// - Native window ergonomics: background hit shield, `isWindowDragRegion(pointPt:)`, automatic
///   `ctx.setScrollEdgePocket(...)`, returned `Layout.contentTopInsetPt`, and `.toolbar` `AXContainer` landmark
public final class WindowToolbar {
    public struct Item: Equatable, Sendable {
        public let id: String
        public let symbol: String
        public let title: String?
        public let label: String
        public var isSelected: Bool
        public var isEnabled: Bool
        public var isProminent: Bool
        /// Stable semantic toggle role for VoiceOver (`AXRole.toggle` regardless of `isSelected`).
        public var isToggle: Bool

        public init(
            id: String,
            symbol: String,
            title: String? = nil,
            label: String,
            isSelected: Bool = false,
            isEnabled: Bool = true,
            isProminent: Bool = false,
            isToggle: Bool? = nil
        ) {
            self.id = id
            self.symbol = symbol
            self.title = title
            self.label = label
            self.isSelected = isSelected
            self.isEnabled = isEnabled
            self.isProminent = isProminent
            self.isToggle = isToggle ?? isSelected
        }
    }

    public struct Group: Equatable, Sendable {
        public let id: String
        public var items: [Item]

        public init(id: String, items: [Item]) {
            self.id = id
            self.items = items
        }

        public static func single(_ item: Item) -> Group {
            Group(id: item.id, items: [item])
        }
    }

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

    public enum CenterContent: Equatable, Sendable {
        case tabs([Tab])
        case title(String, subtitle: String? = nil)
        case empty
    }

    public struct Layout: Equatable, Sendable {
        public let barRectPt: CGRect
        public let contentTopInsetPt: CGFloat
        public let trafficLightReservePt: CGRect
        public let leadingGroupRectsPt: [CGRect]
        public let centerRectPt: CGRect
        public let trailingGroupRectsPt: [CGRect]
        public let interactiveRectsPt: [CGRect]

        public static let empty = Layout(
            barRectPt: .zero,
            contentTopInsetPt: 52,
            trafficLightReservePt: .zero,
            leadingGroupRectsPt: [],
            centerRectPt: .zero,
            trailingGroupRectsPt: [],
            interactiveRectsPt: []
        )

        /// Returns `true` when `pointPt` lies in the draggable titlebar/toolbar background
        /// (inside `barRectPt`, outside traffic lights and all interactive toolbar capsules).
        public func isWindowDragRegion(pointPt: CGPoint) -> Bool {
            guard pointPt.x.isFinite, pointPt.y.isFinite else { return false }
            guard barRectPt.contains(pointPt) else { return false }
            if trafficLightReservePt.width > 0 && trafficLightReservePt.contains(pointPt) {
                return false
            }
            for rect in interactiveRectsPt where rect.contains(pointPt) {
                return false
            }
            return true
        }
    }

    public var leadingGroups: [Group]
    public var center: CenterContent
    public var trailingGroups: [Group]
    public var selectedTabID: String

    /// Leading horizontal clearance reserved for macOS traffic lights (`96 pt` matches macOS 27 native `NSToolbar`;
    /// set to `16 pt` on iOS or chromeless windows).
    public var trafficLightClearancePt: CGFloat = 96

    /// Total unified toolbar band height (`52 pt` = `8 pt` top + `36 pt` capsules + `8 pt` bottom).
    public var barHeightPt: CGFloat = 52

    /// Height of circular buttons, grouped pills, and segmented tab bar (`36 pt` matches macOS 27).
    public var controlHeightPt: CGFloat = 36

    /// Trailing edge margin in logical points.
    public var trailingMarginPt: CGFloat = 14

    /// Spacing between adjacent toolbar groups in logical points.
    public var groupSpacingPt: CGFloat = 10

    /// Automatically engages `ctx.setScrollEdgePocket(...)` when `scrollOffsetY > 0.5`.
    public var enablesScrollEdgePocket: Bool = true

    public private(set) var lastLayout: Layout = .empty

    private let morph = MorphGroup(response: 0.22, dampingFraction: 0.86)
    private var lastTrackRect: CGRect = .zero

    public init(
        leadingGroups: [Group] = [],
        center: CenterContent = .empty,
        trailingGroups: [Group] = [],
        selectedTabID: String? = nil
    ) {
        self.leadingGroups = leadingGroups
        self.center = center
        self.trailingGroups = trailingGroups
        if let explicit = selectedTabID {
            self.selectedTabID = explicit
        } else if case let .tabs(tabs) = center {
            self.selectedTabID = tabs.first?.id ?? ""
        } else {
            self.selectedTabID = ""
        }
    }

    /// Advances the 120 Hz gliding tab-pill spring. Returns `false` once settled (`0 Hz` idle).
    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        morph.step(dt: dt, reduceMotion: reduceMotion)
    }

    /// Returns `true` when `pointPt` lies in the draggable background of the most recently drawn toolbar.
    public func isWindowDragRegion(pointPt: CGPoint) -> Bool {
        lastLayout.isWindowDragRegion(pointPt: pointPt)
    }

    @inline(__always)
    private static func sanitizeFinite(_ value: CGFloat, min lo: CGFloat, max hi: CGFloat, fallback: CGFloat) -> CGFloat {
        guard value.isFinite else { return max(lo, min(hi, fallback)) }
        return max(lo, min(hi, value))
    }

    /// Draws the complete 3-zone macOS 26/27 window toolbar and returns its resolved layout geometry.
    @discardableResult
    public func draw(
        into ctx: RenderContext,
        viewportPt: CGSize,
        originPt: CGPoint = .zero,
        hoveredID: String?,
        focusedID: String?,
        pressedID: String? = nil,
        scrollOffsetY: Float = 0,
        reduceMotion: Bool = false,
        clipPt: CGRect? = nil,
        zOrderBase: Int = 300
    ) -> Layout {
        guard viewportPt.width.isFinite, viewportPt.height.isFinite,
              viewportPt.width > 1, viewportPt.height > 1 else {
            lastLayout = .empty
            return .empty
        }
        let originX: CGFloat = originPt.x.isFinite ? originPt.x : 0
        let originY: CGFloat = originPt.y.isFinite ? originPt.y : 0
        morph.beginFrame()

        // Sanitize all public geometry properties against NaN / Infinity / negative / inverted values.
        let maxBarH = min(160, viewportPt.height)
        let minBarH = min(24, maxBarH)
        let effBarH = Self.sanitizeFinite(barHeightPt, min: minBarH, max: maxBarH, fallback: min(52, maxBarH))
        let minCtrlH = min(20, effBarH)
        let effControlH = Self.sanitizeFinite(controlHeightPt, min: minCtrlH, max: effBarH, fallback: min(36, effBarH))
        let effTrafficClearance = Self.sanitizeFinite(trafficLightClearancePt, min: 0, max: max(0, viewportPt.width - 16), fallback: 96)
        let effTrailingMargin = Self.sanitizeFinite(trailingMarginPt, min: 0, max: max(0, viewportPt.width * 0.25), fallback: 14)
        let effGroupSpacing = Self.sanitizeFinite(groupSpacingPt, min: 0, max: 48, fallback: 10)
        let effScrollY = scrollOffsetY.isFinite ? max(0, scrollOffsetY) : 0
        let effReduceMotion = reduceMotion || ctx.reduceMotion
        let effZOrderBase = min(Int.max - 30, zOrderBase)

        let effectivePressedID = pressedID ?? ctx.pressedElementID
        let barRect = CGRect(x: originX, y: originY, width: viewportPt.width, height: effBarH)
        let topPad = originY + floor((effBarH - effControlH) * 0.5)
        let pillR = Float(effControlH * 0.5)
        let isLight = ctx.palette.isLight
        let isKey = ctx.isWindowKey
        let isFlatChrome = !isKey || ctx.reduceTransparency

        // Optional macOS 26/27 progressive scroll-edge glass pocket as content scrolls underneath (top-level bars only).
        if enablesScrollEdgePocket && originX == 0 && originY == 0 && effScrollY > 0.5 {
            let intensity = min(1.0, max(0.0, effScrollY / 28.0))
            ctx.setScrollEdgePocket(
                barHeightPt: Float(effBarH),
                pocketExtentPt: Float(effBarH + 16),
                intensity: intensity,
                maskSigmaPt: 8.5
            )
        }

        // Semantic AX toolbar landmark + background hit shield (zOrder 300 < controls 320/330).
        // Prevents scrolled content underneath toolbar whitespace or disabled controls from receiving clicks,
        // while routing open-whitespace clicks to window drag via ZeroKitCanvasView's `.group` check.
        ctx.registerAXContainer(AXContainer(
            id: "window_toolbar",
            rectPt: barRect,
            clipRectPt: clipPt,
            role: .toolbar,
            label: "Toolbar"
        ))
        ctx.registerHit(HitRegion(
            id: "window_toolbar_bg",
            rectPt: barRect,
            clipRectPt: clipPt,
            zOrder: effZOrderBase,
            role: .group,
            label: "Toolbar Background",
            groupID: "window_toolbar",
            isEnabled: true,
            isInteractive: true
        ))

        let trafficReserve = effTrafficClearance > 24
            ? CGRect(x: originX, y: originY, width: max(0, effTrafficClearance - 8), height: effBarH)
            : .zero

        // Deterministic shared horizontal budget `[contentMinX, contentMaxX]` so leading & trailing
        // groups never collide with each other, never intrude into traffic lights, and never go negative.
        let contentMinX = max(originX + effTrafficClearance, trafficReserve.width > 0 ? trafficReserve.maxX : originX)
        let contentMaxX = max(contentMinX, originX + viewportPt.width - effTrailingMargin)

        var interactiveRects: [CGRect] = []
        var visibleLeading: [(group: Group, rect: CGRect)] = []
        var visibleTrailing: [(group: Group, rect: CGRect)] = []

        // 1. Place Leading Groups left-to-right within `[contentMinX, contentMaxX]`.
        var leadX = ceil(contentMinX)
        for group in leadingGroups where !group.items.isEmpty {
            let w = ceil(measureGroupWidth(group, controlHeight: effControlH, ctx: ctx))
            let x = ceil(leadX)
            guard x + w <= contentMaxX + 0.5 else { break }
            let r = CGRect(x: x, y: topPad, width: w, height: effControlH)
            visibleLeading.append((group, r))
            leadX = r.maxX + effGroupSpacing
        }
        let leadingMaxX = visibleLeading.last?.rect.maxX ?? contentMinX

        // 2. Place Trailing Groups right-to-left within `[trailingFloorX, contentMaxX]`.
        let trailingFloorX = ceil(visibleLeading.isEmpty ? contentMinX : (leadingMaxX + effGroupSpacing))
        var trailRight = floor(contentMaxX)
        var trailingReversed: [(group: Group, rect: CGRect)] = []
        for group in trailingGroups.reversed() where !group.items.isEmpty {
            let w = ceil(measureGroupWidth(group, controlHeight: effControlH, ctx: ctx))
            let x = floor(trailRight - w)
            guard x >= trailingFloorX, x + w <= trailRight else { break }
            let r = CGRect(x: x, y: topPad, width: w, height: effControlH)
            trailingReversed.append((group, r))
            trailRight = r.minX - effGroupSpacing
        }
        visibleTrailing = trailingReversed.reversed()

        let leadingRects = visibleLeading.map(\.rect)
        let trailingRects = visibleTrailing.map(\.rect)
        interactiveRects.append(contentsOf: leadingRects)
        interactiveRects.append(contentsOf: trailingRects)
        let trailingMinX = trailingRects.first?.minX ?? contentMaxX

        // 3. Draw Leading & Trailing Groups.
        for entry in visibleLeading {
            drawGroup(
                entry.group,
                in: entry.rect,
                controlHeight: effControlH,
                radiusPt: pillR,
                ctx: ctx,
                hoveredID: hoveredID,
                focusedID: focusedID,
                pressedID: effectivePressedID,
                isLight: isLight,
                isKey: isKey,
                isFlatChrome: isFlatChrome,
                clipPt: clipPt,
                zOrder: effZOrderBase + 20
            )
        }

        for entry in visibleTrailing {
            drawGroup(
                entry.group,
                in: entry.rect,
                controlHeight: effControlH,
                radiusPt: pillR,
                ctx: ctx,
                hoveredID: hoveredID,
                focusedID: focusedID,
                pressedID: effectivePressedID,
                isLight: isLight,
                isKey: isKey,
                isFlatChrome: isFlatChrome,
                clipPt: clipPt,
                zOrder: effZOrderBase + 20
            )
        }

        // 4. Lay out & draw Center Zone strictly inside `[centerSafeMinX, centerSafeMaxX]`.
        let centerSafeMinX = visibleLeading.isEmpty ? contentMinX : (leadingMaxX + effGroupSpacing)
        let centerSafeMaxX = visibleTrailing.isEmpty ? contentMaxX : (trailingMinX - effGroupSpacing)
        let centerAvailW = max(0, centerSafeMaxX - centerSafeMinX)

        var centerRect: CGRect = .zero
        switch center {
        case .empty:
            break

        case let .title(title, subtitle):
            if centerAvailW > 48 {
                let titleCol = inkColor(isLight: isLight, isKey: isKey, isPrimary: true, isEnabled: true, ctx: ctx)
                let subCol = inkColor(isLight: isLight, isKey: isKey, isPrimary: false, isEnabled: true, ctx: ctx)
                let titleW = min(centerAvailW, CGFloat(ctx.atlas.measureWidth(text: title, role: .semibold, sizePt: 13.5)))
                let idealX = round(originX + viewportPt.width * 0.5 - titleW * 0.5)
                let clampedX = max(centerSafeMinX, min(centerSafeMaxX - titleW, idealX))
                if let subtitle, !subtitle.isEmpty, effControlH >= 32 {
                    let subW = min(centerAvailW, CGFloat(ctx.atlas.measureWidth(text: subtitle, role: .regular, sizePt: 11)))
                    let subX = max(centerSafeMinX, min(centerSafeMaxX - subW, round(originX + viewportPt.width * 0.5 - subW * 0.5)))
                    ctx.drawText(title, xPt: Float(clampedX), yPt: Float(topPad + 2), role: .semibold, sizePt: 13.5, color: titleCol, maxWidthPt: centerAvailW, clipPt: clipPt, layer: .glassChrome)
                    ctx.drawText(subtitle, xPt: Float(subX), yPt: Float(topPad + 19), role: .regular, sizePt: 11, color: subCol, maxWidthPt: centerAvailW, clipPt: clipPt, layer: .glassChrome)
                    centerRect = CGRect(x: min(clampedX, subX), y: topPad, width: max(titleW, subW), height: effControlH)
                } else {
                    let titleY = ctx.centeredTextOriginY(centerYPt: topPad + effControlH * 0.5, role: .semibold, sizePt: 13.5, applyTextScale: false)
                    ctx.drawText(title, xPt: Float(clampedX), yPt: titleY, role: .semibold, sizePt: 13.5, color: titleCol, maxWidthPt: centerAvailW, clipPt: clipPt, layer: .glassChrome)
                    centerRect = CGRect(x: clampedX, y: topPad, width: titleW, height: effControlH)
                }
            }

        case let .tabs(tabs):
            if !tabs.isEmpty {
                let drawn = drawCenterTabs(
                    tabs,
                    originX: originX,
                    viewportW: viewportPt.width,
                    safeMinX: centerSafeMinX,
                    safeMaxX: centerSafeMaxX,
                    topPad: topPad,
                    controlHeight: effControlH,
                    radiusPt: pillR,
                    ctx: ctx,
                    hoveredID: hoveredID,
                    focusedID: focusedID,
                    pressedID: effectivePressedID,
                    isLight: isLight,
                    isKey: isKey,
                    isFlatChrome: isFlatChrome,
                    snapMotion: effReduceMotion,
                    clipPt: clipPt,
                    zOrder: effZOrderBase + 30
                )
                if drawn.width > 0 {
                    centerRect = drawn
                    interactiveRects.append(centerRect)
                }
            }
        }

        let layout = Layout(
            barRectPt: barRect,
            contentTopInsetPt: effBarH,
            trafficLightReservePt: trafficReserve,
            leadingGroupRectsPt: leadingRects,
            centerRectPt: centerRect,
            trailingGroupRectsPt: trailingRects,
            interactiveRectsPt: interactiveRects
        )
        lastLayout = layout
        return layout
    }

    /// Handles toolbar tab selection (`toolbar.tab.<id>`). Returns `true` when consumed.
    @discardableResult
    public func handleAction(id: String) -> Bool {
        guard id.hasPrefix("toolbar.tab.") else { return false }
        let key = String(id.dropFirst("toolbar.tab.".count))
        guard case let .tabs(tabs) = center, tabs.contains(where: { $0.id == key }) else {
            return false
        }
        selectedTabID = key
        return true
    }

    // MARK: - Calibrated macOS 27 Chrome Primitives

    /// Draws an outer macOS 27 toolbar glass capsule (or matte flat capsule when `!isWindowKey` / Reduce Transparency).
    private func drawOuterCapsule(
        _ rect: CGRect,
        radiusPt: Float,
        ctx: RenderContext,
        isLight: Bool,
        isKey: Bool,
        isFlatChrome: Bool,
        prominentAccent: Bool = false,
        clipPt: CGRect? = nil
    ) {
        if isFlatChrome {
            // Exact measured macOS 27 inactive / Reduce Transparency chrome: zero drop shadow, matte solid fill + crisp 0.5pt hairline.
            let fill: SIMD4<Float>
            if prominentAccent {
                fill = isKey
                    ? ctx.palette.accent
                    : (isLight ? SIMD4(0.941, 0.941, 0.941, 1.0) : SIMD4(0.196, 0.196, 0.196, 1.0))
            } else {
                fill = isLight
                    ? SIMD4(0.941, 0.941, 0.941, 1.0) // L=240
                    : SIMD4(0.196, 0.196, 0.196, 1.0) // L=50
            }
            let border: SIMD4<Float> = ctx.increaseContrast
                ? ctx.palette.borderStrong
                : (isLight ? SIMD4(0, 0, 0, 0.08) : SIMD4(0, 0, 0, 0.24))
            ctx.addRect(
                rect,
                radiusPt: radiusPt,
                fill: fill,
                border: border,
                borderWidthPt: ctx.increaseContrast ? 1.0 : 0.5,
                clipPt: clipPt,
                layer: .glassChrome
            )
            return
        }

        // Active window macOS 27 Liquid Glass:
        // Exact QuartzCore 36pt toolbar drop shadow: downward-offset hollow shadow (`offsetY = 6.5pt`, `sigma = 4.5pt`,
        // zero bleed above top edge, whisper-faint below).
        ctx.addSoftShadow(
            rect,
            radiusPt: radiusPt,
            sigmaPt: 4.5,
            offsetYPt: 6.5,
            color: SIMD4<Float>(0, 0, 0, isLight ? 0.016 : 0.060),
            occluderOpaque: true,
            clipPt: clipPt,
            layer: .glassChrome
        )

        let tint: SIMD4<Float>?
        if prominentAccent {
            tint = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.84)
        } else {
            tint = nil
        }

        // borderWidthPt: 0 lets Mode 1's calibrated Apple specular catch-light & 0.5pt outer bevel render cleanly
        // without double-stroking; Increase Contrast adds a crisp 1pt WCAG border.
        ctx.addLiquidGlass(
            rect,
            radiusPt: radiusPt,
            tint: tint,
            border: ctx.increaseContrast ? ctx.palette.borderStrong : .zero,
            borderWidthPt: ctx.increaseContrast ? 1.0 : 0.0,
            strength: ctx.themeGlassStrength(1.0),
            clipPt: clipPt,
            layer: .glassChrome
        )
    }

    /// Draws Apple's macOS 27 soft exterior focus halo around the focused pill/circle only.
    private func drawFocusRing(_ rect: CGRect, radiusPt: Float, ctx: RenderContext, clipPt: CGRect? = nil) {
        let a = ctx.palette.accent
        ctx.addRect(
            rect.insetBy(dx: -1.5, dy: -1.5),
            radiusPt: radiusPt + 1.5,
            fill: .zero,
            border: SIMD4<Float>(a.x, a.y, a.z, ctx.palette.isLight ? 0.50 : 0.46),
            borderWidthPt: 3.0,
            clipPt: clipPt,
            layer: .glassChrome
        )
    }

    private func inkColor(
        isLight: Bool,
        isKey: Bool,
        isPrimary: Bool,
        isEnabled: Bool,
        onProminent: Bool = false,
        ctx: RenderContext
    ) -> SIMD4<Float> {
        if onProminent && isKey {
            let fg = Theme.filledForeground(on: ctx.palette.accent, increaseContrast: ctx.increaseContrast)
            return SIMD4<Float>(fg.x, fg.y, fg.z, isEnabled ? 0.96 : 0.50)
        }
        if !isEnabled {
            return isLight ? SIMD4(0, 0, 0, 0.30) : SIMD4(1, 1, 1, 0.32)
        }
        if !isKey {
            // Exact measured macOS 27 inactive toolbar text/icon luminance (Light L=164 -> 0.36, Dark L=101..121 -> 0.38).
            return isLight ? SIMD4(0, 0, 0, 0.36) : SIMD4(1, 1, 1, 0.38)
        }
        if isLight {
            return SIMD4<Float>(0, 0, 0, isPrimary ? 0.90 : 0.86)
        } else {
            return SIMD4<Float>(1, 1, 1, isPrimary ? 0.94 : 0.86)
        }
    }

    // MARK: - Leading / Trailing Groups

    private func measureItemWidth(_ item: Item, controlHeight: CGFloat, ctx: RenderContext, isSingle: Bool) -> CGFloat {
        if let title = item.title, !title.isEmpty {
            let textW = CGFloat(ctx.atlas.measureWidth(text: title, role: .regular, sizePt: 13))
            let symW: CGFloat = item.symbol.isEmpty ? 0 : 18
            return ceil(textW + symW + 24)
        }
        return isSingle ? controlHeight : max(28, controlHeight)
    }

    private func measureGroupWidth(_ group: Group, controlHeight: CGFloat, ctx: RenderContext) -> CGFloat {
        let isSingle = group.items.count == 1
        if isSingle, let first = group.items.first {
            return measureItemWidth(first, controlHeight: controlHeight, ctx: ctx, isSingle: true)
        }
        let innerPadX: CGFloat = min(4.0, max(1.0, floor((controlHeight - 12.0) * 0.5)))
        let sum = group.items.reduce(CGFloat(0)) { $0 + measureItemWidth($1, controlHeight: controlHeight, ctx: ctx, isSingle: false) }
        return ceil(sum + innerPadX * 2)
    }

    private func drawGroup(
        _ group: Group,
        in rect: CGRect,
        controlHeight: CGFloat,
        radiusPt: Float,
        ctx: RenderContext,
        hoveredID: String?,
        focusedID: String?,
        pressedID: String?,
        isLight: Bool,
        isKey: Bool,
        isFlatChrome: Bool,
        clipPt: CGRect?,
        zOrder: Int
    ) {
        let isSingle = group.items.count == 1
        let isSingleProminent = isSingle && (group.items.first?.isProminent == true)
        let inset = min(4.0, max(1.0, floor((controlHeight - 12.0) * 0.5)))

        drawOuterCapsule(
            rect,
            radiusPt: radiusPt,
            ctx: ctx,
            isLight: isLight,
            isKey: isKey,
            isFlatChrome: isFlatChrome,
            prominentAccent: isSingleProminent,
            clipPt: clipPt
        )

        if isSingle, let item = group.items.first {
            let isHov = isKey && item.isEnabled && (hoveredID == item.id)
            let isPrs = isKey && item.isEnabled && (pressedID == item.id)
            let isFoc = isKey && item.isEnabled && (focusedID == item.id)

            // Borderless highlight inside single button (exact measured macOS 27 pressed delta: -20/255 Light, +20/255 Dark).
            if isKey && (isPrs || isHov || item.isSelected) && !isSingleProminent {
                let fill: SIMD4<Float>
                if isFlatChrome {
                    // Active Reduce Transparency press/selected feedback
                    if isPrs {
                        fill = isLight ? SIMD4(0.81, 0.81, 0.81, 1.0) : SIMD4(0.33, 0.33, 0.33, 1.0)
                    } else if item.isSelected {
                        fill = isLight ? SIMD4(0.863, 0.863, 0.863, 1.0) : SIMD4(0.275, 0.275, 0.275, 1.0)
                    } else {
                        fill = isLight ? SIMD4(0.90, 0.90, 0.90, 1.0) : SIMD4(0.235, 0.235, 0.235, 1.0)
                    }
                } else if isPrs {
                    fill = isLight ? SIMD4(0, 0, 0, 0.085) : SIMD4(1, 1, 1, 0.105)
                } else if item.isSelected {
                    fill = isLight ? SIMD4(0, 0, 0, 0.082) : SIMD4(1, 1, 1, 0.105)
                } else {
                    fill = isLight ? SIMD4(0, 0, 0, 0.042) : SIMD4(1, 1, 1, 0.055)
                }
                ctx.addRect(rect, radiusPt: radiusPt, fill: fill, clipPt: clipPt, layer: .glassChrome)
            } else if isKey && isSingleProminent && (isPrs || isHov) {
                let overlay = isPrs ? SIMD4<Float>(0, 0, 0, 0.14) : SIMD4<Float>(1, 1, 1, 0.08)
                ctx.addRect(rect, radiusPt: radiusPt, fill: overlay, clipPt: clipPt, layer: .glassChrome)
            } else if !isKey && item.isSelected {
                let fill = isLight ? SIMD4<Float>(0.863, 0.863, 0.863, 1.0) : SIMD4<Float>(0.275, 0.275, 0.275, 1.0)
                ctx.addRect(rect.insetBy(dx: inset, dy: inset), radiusPt: max(4, radiusPt - Float(inset)), fill: fill, clipPt: clipPt, layer: .glassChrome)
            }

            if isFoc {
                drawFocusRing(rect, radiusPt: radiusPt, ctx: ctx, clipPt: clipPt)
            }

            drawItemGlyphAndTitle(item, in: rect, ctx: ctx, isLight: isLight, isKey: isKey, onProminent: isSingleProminent, clipPt: clipPt)
            ctx.registerHit(HitRegion(
                id: item.id,
                rectPt: rect,
                clipRectPt: clipPt,
                zOrder: zOrder,
                role: item.isToggle ? .toggle : .button,
                label: item.label,
                groupID: "window_toolbar",
                isSelected: item.isSelected,
                isFocused: isFoc,
                isEnabled: item.isEnabled,
                cursor: item.isEnabled ? .pointingHand : .arrow,
                suppressDefaultFocusRing: true
            ))
            return
        }

        // Multi-item grouped capsule (e.g., [Share | Search] or [Back | Forward]):
        // Seamless single Liquid Glass outer shell with borderless inset pill highlights per slot.
        let slotH = max(12, rect.height - inset * 2)
        let slotR = Float(slotH * 0.5)
        var x = rect.minX + inset
        for item in group.items {
            let slotW = measureItemWidth(item, controlHeight: controlHeight, ctx: ctx, isSingle: false)
            let slotRect = CGRect(x: x, y: rect.minY + inset, width: slotW, height: slotH)
            x += slotW

            let isHov = isKey && item.isEnabled && (hoveredID == item.id)
            let isPrs = isKey && item.isEnabled && (pressedID == item.id)
            let isFoc = isKey && item.isEnabled && (focusedID == item.id)

            if item.isSelected || isHov || isPrs {
                let fill: SIMD4<Float>
                if !isKey {
                    fill = isLight ? SIMD4(0.863, 0.863, 0.863, 1.0) : SIMD4(0.275, 0.275, 0.275, 1.0)
                } else if isFlatChrome {
                    if isPrs {
                        fill = isLight ? SIMD4(0.81, 0.81, 0.81, 1.0) : SIMD4(0.33, 0.33, 0.33, 1.0)
                    } else if item.isSelected {
                        fill = isLight ? SIMD4(0.863, 0.863, 0.863, 1.0) : SIMD4(0.275, 0.275, 0.275, 1.0)
                    } else {
                        fill = isLight ? SIMD4(0.90, 0.90, 0.90, 1.0) : SIMD4(0.235, 0.235, 0.235, 1.0)
                    }
                } else if isPrs {
                    fill = isLight ? SIMD4(0, 0, 0, item.isSelected ? 0.125 : 0.085) : SIMD4(1, 1, 1, item.isSelected ? 0.155 : 0.105)
                } else if item.isSelected {
                    fill = isLight ? SIMD4(0, 0, 0, 0.082) : SIMD4(1, 1, 1, 0.105)
                } else {
                    fill = isLight ? SIMD4(0, 0, 0, 0.042) : SIMD4(1, 1, 1, 0.055)
                }
                ctx.addRect(slotRect, radiusPt: slotR, fill: fill, clipPt: clipPt, layer: .glassChrome)
            }

            if isFoc {
                drawFocusRing(slotRect, radiusPt: slotR, ctx: ctx, clipPt: clipPt)
            }

            drawItemGlyphAndTitle(item, in: slotRect, ctx: ctx, isLight: isLight, isKey: isKey, onProminent: false, clipPt: clipPt)
            ctx.registerHit(HitRegion(
                id: item.id,
                rectPt: slotRect,
                clipRectPt: clipPt,
                zOrder: zOrder,
                role: item.isToggle ? .toggle : .button,
                label: item.label,
                groupID: "window_toolbar",
                isSelected: item.isSelected,
                isFocused: isFoc,
                isEnabled: item.isEnabled,
                cursor: item.isEnabled ? .pointingHand : .arrow,
                suppressDefaultFocusRing: true
            ))
        }
    }

    private func drawItemGlyphAndTitle(
        _ item: Item,
        in rect: CGRect,
        ctx: RenderContext,
        isLight: Bool,
        isKey: Bool,
        onProminent: Bool,
        clipPt: CGRect?
    ) {
        let col = inkColor(isLight: isLight, isKey: isKey, isPrimary: item.isSelected || onProminent, isEnabled: item.isEnabled, onProminent: onProminent, ctx: ctx)
        let effClip = clipPt.map { $0.intersection(rect) } ?? rect
        if let title = item.title, !title.isEmpty {
            let textW = CGFloat(ctx.atlas.measureWidth(text: title, role: .regular, sizePt: 13))
            let rawSymW = item.symbol.isEmpty ? 0 : ctx.measureSymbolSize(item.symbol, pointSize: 13.0, role: .regular).width
            let symW: CGFloat = rawSymW > 0 ? min(16, max(10, rawSymW)) : 0
            let symGap: CGFloat = symW > 0 ? 5.0 : 0
            let startX = rect.midX - (symW + symGap + textW) * 0.5
            if symW > 0 {
                ctx.drawSymbol(item.symbol, centerXPt: Float(startX + symW * 0.5), centerYPt: Float(rect.midY), pointSize: 13.0, role: .regular, color: col, clipPt: effClip, layer: .glassChrome)
            }
            let textY = ctx.centeredTextOriginY(centerYPt: rect.midY, role: .regular, sizePt: 13, applyTextScale: false)
            ctx.drawText(title, xPt: Float(startX + symW + symGap), yPt: textY, role: .regular, sizePt: 13, color: col, clipPt: effClip, layer: .glassChrome)
        } else if !item.symbol.isEmpty {
            ctx.drawSymbol(item.symbol, centerXPt: Float(rect.midX), centerYPt: Float(rect.midY), pointSize: 14.0, role: .regular, color: col, clipPt: effClip, layer: .glassChrome)
        }
    }

    // MARK: - Center Liquid Glass Segmented Tab Bar

    private func drawCenterTabs(
        _ tabs: [Tab],
        originX: CGFloat,
        viewportW: CGFloat,
        safeMinX: CGFloat,
        safeMaxX: CGFloat,
        topPad: CGFloat,
        controlHeight: CGFloat,
        radiusPt: Float,
        ctx: RenderContext,
        hoveredID: String?,
        focusedID: String?,
        pressedID: String?,
        isLight: Bool,
        isKey: Bool,
        isFlatChrome: Bool,
        snapMotion: Bool,
        clipPt: CGRect?,
        zOrder: Int
    ) -> CGRect {
        // Always normalize invalid `selectedTabID` to the first tab even if center collapses on narrow viewports.
        if !tabs.contains(where: { $0.id == selectedTabID }), let firstTab = tabs.first {
            selectedTabID = firstTab.id
        }

        let inset: CGFloat = min(4.0, max(1.0, floor((controlHeight - 12.0) * 0.5)))
        let segH = max(12.0, controlHeight - inset * 2)
        let segR = Float(segH * 0.5)
        let padX: CGFloat = 14.0
        let availW = max(0, safeMaxX - safeMinX)
        let minUsableTabW: CGFloat = 32.0
        let minRequiredTrackW = CGFloat(tabs.count) * minUsableTabW + inset * 2

        // Deterministic overflow policy: when available center space cannot fit usable tabs
        // without encroaching on leading/trailing controls, collapse the center tab bar cleanly.
        guard availW >= minRequiredTrackW else {
            lastTrackRect = .zero
            return .zero
        }

        var naturalWidths: [CGFloat] = []
        naturalWidths.reserveCapacity(tabs.count)
        for tab in tabs {
            let textW = CGFloat(ctx.atlas.measureWidth(text: tab.title, role: .regular, sizePt: 13))
            let symW: CGFloat = tab.symbol != nil ? 18 : 0
            naturalWidths.append(ceil(max(56, textW + symW + padX * 2)))
        }
        let naturalContentW = naturalWidths.reduce(0, +)
        let maxContentW = availW - inset * 2
        let widths: [CGFloat]
        if naturalContentW <= maxContentW {
            widths = naturalWidths
        } else {
            // Strictly fit inside `maxContentW` while preserving minimum usable width per tab.
            let ratio = maxContentW / max(1, naturalContentW)
            var scaled = naturalWidths.map { max(minUsableTabW, floor($0 * ratio)) }
            var excess = scaled.reduce(0, +) - maxContentW
            var idx = 0
            while excess > 0 && idx < scaled.count * 4 {
                let i = idx % scaled.count
                if scaled[i] > minUsableTabW {
                    let trim = min(excess, scaled[i] - minUsableTabW)
                    scaled[i] -= trim
                    excess -= trim
                }
                idx += 1
            }
            widths = scaled
        }
        let totalW = min(availW, widths.reduce(0, +) + inset * 2)

        let idealX = round(originX + viewportW * 0.5 - totalW * 0.5)
        let trackX = max(safeMinX, min(safeMaxX - totalW, idealX))
        let trackRect = CGRect(x: trackX, y: topPad, width: totalW, height: controlHeight)
        let trackMoved = abs(trackRect.minX - lastTrackRect.minX) > 0.5
            || abs(trackRect.width - lastTrackRect.width) > 0.5
            || abs(trackRect.minY - lastTrackRect.minY) > 0.5
            || abs(trackRect.height - lastTrackRect.height) > 0.5
        lastTrackRect = trackRect

        drawOuterCapsule(
            trackRect,
            radiusPt: radiusPt,
            ctx: ctx,
            isLight: isLight,
            isKey: isKey,
            isFlatChrome: isFlatChrome,
            clipPt: clipPt
        )

        var segRects: [CGRect] = []
        segRects.reserveCapacity(tabs.count)
        var x = ctx.isRTL ? (trackRect.maxX - inset) : (trackRect.minX + inset)
        var activeTarget: CGRect?
        var activeIndex: Int?
        for (i, tab) in tabs.enumerated() {
            let segX = ctx.isRTL ? (x - widths[i]) : x
            let r = CGRect(x: segX, y: trackRect.minY + inset, width: widths[i], height: segH)
            segRects.append(r)
            if tab.id == selectedTabID {
                activeTarget = r
                activeIndex = i
            }
            if ctx.isRTL { x -= widths[i] } else { x += widths[i] }
        }
        if activeTarget == nil, let first = segRects.first, let firstTab = tabs.first {
            activeTarget = first
            activeIndex = 0
            selectedTabID = firstTab.id
        }

        // Gliding 120 Hz borderless selected pill (0pt stroke, exact macOS 27 Light/Dark active & inactive fills).
        if let target = activeTarget, let activeIdx = activeIndex {
            let activeHitID = "toolbar.tab.\(tabs[activeIdx].id)"
            let isSelPressed = isKey && (pressedID == activeHitID)
            let morphed = morph.resolve(
                id: "window_toolbar_tab_pill",
                targetRect: target,
                targetRadiusPt: segR,
                reduceMotion: snapMotion || trackMoved
            )
            let pillFill: SIMD4<Float>
            if isFlatChrome {
                if isKey && isSelPressed {
                    pillFill = isLight
                        ? SIMD4<Float>(0.81, 0.81, 0.81, 1.0)
                        : SIMD4<Float>(0.33, 0.33, 0.33, 1.0)
                } else {
                    pillFill = isLight
                        ? SIMD4<Float>(0.863, 0.863, 0.863, 1.0) // L=220
                        : SIMD4<Float>(0.275, 0.275, 0.275, 1.0) // L=70
                }
            } else if isLight {
                pillFill = SIMD4<Float>(0, 0, 0, isSelPressed ? 0.125 : 0.082) // L=230 over 250 track
            } else {
                pillFill = SIMD4<Float>(1, 1, 1, isSelPressed ? 0.155 : 0.105) // L=80 over 60 track
            }
            let pillClip = clipPt.map { $0.intersection(trackRect) } ?? trackRect
            ctx.addRect(morphed.rect, radiusPt: morphed.radiusPt, fill: pillFill, clipPt: pillClip, layer: .glassChrome)
        }

        for (i, tab) in tabs.enumerated() {
            let r = segRects[i]
            let hitID = "toolbar.tab.\(tab.id)"
            let isSel = (i == activeIndex)
            let isHov = isKey && (hoveredID == hitID)
            let isPrs = isKey && (pressedID == hitID)
            let isFoc = isKey && (focusedID == hitID)
            let segClip = clipPt.map { $0.intersection(r) } ?? r

            // Borderless hover / press pill on unselected segment.
            if !isSel && (isHov || isPrs) {
                let hovFill: SIMD4<Float>
                if isFlatChrome {
                    hovFill = isLight
                        ? (isPrs ? SIMD4<Float>(0.84, 0.84, 0.84, 1.0) : SIMD4<Float>(0.90, 0.90, 0.90, 1.0))
                        : (isPrs ? SIMD4<Float>(0.30, 0.30, 0.30, 1.0) : SIMD4<Float>(0.235, 0.235, 0.235, 1.0))
                } else if isLight {
                    hovFill = SIMD4<Float>(0, 0, 0, isPrs ? 0.085 : 0.042) // L=240 hovered / L=230 pressed
                } else {
                    hovFill = SIMD4<Float>(1, 1, 1, isPrs ? 0.105 : 0.055) // L=70 hovered / L=80 pressed
                }
                ctx.addRect(r, radiusPt: segR, fill: hovFill, clipPt: clipPt, layer: .glassChrome)
            }

            // Native macOS 27 keyboard focus halo on the focused pill only.
            if isFoc {
                drawFocusRing(r, radiusPt: segR, ctx: ctx, clipPt: clipPt)
            }

            let textCol = inkColor(isLight: isLight, isKey: isKey, isPrimary: isSel || isHov, isEnabled: true, ctx: ctx)
            let hasTitle = !tab.title.isEmpty
            let textW = hasTitle ? CGFloat(ctx.atlas.measureWidth(text: tab.title, role: .regular, sizePt: 13)) : 0
            let rawSymW = tab.symbol.map { ctx.measureSymbolSize($0, pointSize: 12.5, role: .regular).width } ?? 0
            let symW: CGFloat = rawSymW > 0 ? min(16, max(10, rawSymW)) : 0
            let symGap: CGFloat = (symW > 0 && hasTitle) ? 5.0 : 0
            let iconLeadW = symW + symGap
            let contentW = min(r.width - 8, iconLeadW + textW)
            let startX = r.midX - contentW * 0.5

            let maxTextW = max(0, r.width - iconLeadW - 8)
            let drawnTextW = min(maxTextW, textW)
            let symCenterX: CGFloat = ctx.isRTL
                ? (startX + drawnTextW + symGap + symW * 0.5)
                : (startX + symW * 0.5)
            let textX: CGFloat = ctx.isRTL ? startX : (startX + iconLeadW)

            if let sym = tab.symbol, symW > 0 {
                ctx.drawSymbol(sym, centerXPt: Float(symCenterX), centerYPt: Float(r.midY), pointSize: 12.5, role: .regular, color: textCol, clipPt: segClip, layer: .glassChrome)
            }
            if hasTitle && maxTextW > 4 {
                let tabTextY = ctx.centeredTextOriginY(centerYPt: r.midY, role: .regular, sizePt: 13, applyTextScale: false)
                ctx.drawText(
                    tab.title,
                    xPt: Float(textX),
                    yPt: tabTextY,
                    role: .regular,
                    sizePt: 13,
                    color: textCol,
                    maxWidthPt: maxTextW,
                    clipPt: segClip,
                    layer: .glassChrome,
                    applyTextScale: false
                )
            }

            ctx.registerHit(HitRegion(
                id: hitID,
                rectPt: r,
                clipRectPt: clipPt,
                zOrder: zOrder,
                role: .tab,
                label: tab.title,
                groupID: "window_toolbar",
                isSelected: isSel,
                isFocused: isFoc,
                cursor: .pointingHand,
                suppressDefaultFocusRing: true,
                focusGroupID: "window_toolbar_tabs"
            ))
        }

        return trackRect
    }
}
