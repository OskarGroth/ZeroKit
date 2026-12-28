import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Lightweight keyed 120 Hz animation state store for ZeroKit's composable `shadcn`-style Metal components.
///
/// Keeps spring animations (`ZKSwitch`, `ZKSegmented`, `ZKDisclosure`, custom micro-interactions)
/// decoupled from draw calls while guaranteeing true `0 Hz` idle settle once all springs rest.
public final class ControlStateStore {
    private var springs: [String: Spring1D] = [:]

    public init() {}

    /// Reads or lazily initializes a keyed spring, updating its target, stiffness, and damping for the current frame.
    @discardableResult
    public func spring(
        id: String,
        target: Float,
        stiffness: Float = 500,
        damping: Float = 36,
        reduceMotion: Bool = false
    ) -> Float {
        let safeTarget = target.isFinite ? target : 0
        let safeStiff = stiffness.isFinite ? max(1, min(10_000, stiffness)) : 500
        let safeDamp = damping.isFinite ? max(1, min(1_000, damping)) : 36
        if var existing = springs[id] {
            existing.stiffness = safeStiff
            existing.damping = safeDamp
            if reduceMotion || !existing.value.isFinite || !existing.velocity.isFinite {
                existing.snap(to: safeTarget)
            } else {
                existing.target = safeTarget
            }
            springs[id] = existing
            return existing.value
        }
        let initial = Spring1D(value: safeTarget, target: safeTarget, stiffness: safeStiff, damping: safeDamp)
        springs[id] = initial
        return initial.value
    }

    /// Snaps a keyed spring immediately to `value` with zero velocity.
    public func snap(id: String, to value: Float, stiffness: Float = 500, damping: Float = 36) {
        let safe = value.isFinite ? value : 0
        let safeStiff = stiffness.isFinite ? max(1, min(10_000, stiffness)) : 500
        let safeDamp = damping.isFinite ? max(1, min(1_000, damping)) : 36
        springs[id] = Spring1D(value: safe, target: safe, stiffness: safeStiff, damping: safeDamp)
    }

    /// Removes a single spring key (useful when dynamic list rows are deleted).
    public func remove(id: String) {
        springs.removeValue(forKey: id)
    }

    /// Drops any spring keys not present in `activeKeys` to keep dynamic lists memory-bounded.
    public func prune(keeping activeKeys: Set<String>) {
        springs = springs.filter { activeKeys.contains($0.key) }
    }

    /// Steps every active spring in the store; returns `true` only while at least one spring is still moving.
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        let safeDt = max(0, min(0.05, dt.isFinite ? dt : 0))
        var active = false
        for key in springs.keys {
            guard var sp = springs[key] else { continue }
            if !sp.value.isFinite || !sp.velocity.isFinite || !sp.target.isFinite {
                sp.snap(to: sp.target.isFinite ? sp.target : 0)
                springs[key] = sp
                continue
            }
            if reduceMotion {
                if abs(sp.value - sp.target) > 1e-4 || abs(sp.velocity) > 1e-4 {
                    sp.snap(to: sp.target)
                    springs[key] = sp
                }
            } else if sp.step(dt: safeDt) {
                springs[key] = sp
                active = true
            } else {
                springs[key] = sp
            }
        }
        return active
    }

    /// Removes all stored animation state.
    public func reset() {
        springs.removeAll(keepingCapacity: true)
    }
}

/// Compatibility alias for `ControlStateStore`.
public typealias ZeroKitControlStateStore = ControlStateStore

/// Visual variant for `Components.drawButton`.
public enum ButtonVariant: Sendable, Equatable {
    case primary
    case secondary
    case destructive
    case ghost
    case glass
}

/// Compatibility alias for `ButtonVariant`.
public typealias ZKButtonVariant = ButtonVariant

/// Ergonomic `FlexLayout` draw scope resolving named layout rects against `RenderContext` once per frame.
public struct LayoutScope {
    public let resolved: ResolvedRect

    public init(ctx: RenderContext, root: LayoutBox, in boundsPt: CGRect, isRTL: Bool? = nil) {
        self.resolved = ctx.computeLayout(root, in: boundsPt, isRTL: isRTL ?? ctx.isRTL)
    }

    /// Looks up a child layout box's resolved frame in points by `id`.
    public func rect(_ id: String) -> CGRect {
        resolved.rect(id) ?? .zero
    }
}

/// Compatibility alias for `LayoutScope`.
public typealias ZeroKitLayoutScope = LayoutScope

/// Canonical, theme-tokenized, macOS 27 / iOS 27 Liquid Glass composable control kit (`shadcn/ui` for Metal).
///
/// Pure `ZeroKitCore` (zero AppKit / UIKit / SwiftUI):
/// - Every control reads directly from `ctx.theme` / `ctx.palette` and scales corners via `ctx.themeRadius(...)`.
/// - Every control registers proper `HitRegion` + VoiceOver `AXRole` + labels + values + cursor hints.
/// - Compatible with `ctx.drawsDefaultFocusRing = true` for automatic keyboard-only Tab focus rings.
/// Compatibility alias for `Components`.
public typealias ZeroKitComponents = Components

public enum Components {

    // MARK: - ZKCard

    /// Draws a grouped concentric card surface adapting to `ctx.palette` or behind-window luma when `transparentBackdrop == true`.
    public static func drawCard(
        into ctx: RenderContext,
        rectPt: CGRect,
        cornerRadiusPt: Float = 14,
        transparentBackdrop: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let radius = ctx.themeRadius(cornerRadiusPt)
        let fill: SIMD4<Float> = transparentBackdrop
            ? ctx.adaptiveGlassTint(
                darkTint: SIMD4<Float>(0.12, 0.13, 0.16, 0.44),
                lightTint: SIMD4<Float>(0.97, 0.98, 1.0, 0.58),
                midtoneAlphaBoost: 0.22
            )
            : pal.surfaceElevated
        ctx.addRect(
            rectPt,
            radiusPt: radius,
            fill: fill,
            border: pal.border,
            borderWidthPt: 0.75,
            clipPt: clipPt,
            layer: targetLayer
        )
    }

    // MARK: - ZKButton

    /// Draws a theme-tokenized push button (capsule or rounded per `ctx.theme.radiusScale`) with hover/press feedback and `AXRole.button`.
    @discardableResult
    public static func drawButton(
        into ctx: RenderContext,
        id: String,
        title: String,
        symbol: String? = nil,
        rectPt: CGRect,
        variant: ZKButtonVariant = .secondary,
        cornerRadiusPt: Float? = nil,
        isHovered: Bool = false,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isDisabled: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let pal = ctx.palette
        // Default `.glass` buttons to `.glassChrome` (post-blur pass) so Liquid Glass refracts the scene backdrop!
        let targetLayer = layer ?? (variant == .glass ? .glassChrome : ctx.activeLayer)
        let defaultR = min(Float(rectPt.height) * 0.5, ctx.themeRadius(10))
        let radius = cornerRadiusPt.map { ctx.themeRadius($0) } ?? defaultR
        let hoverBoost: Float = (isHovered && !isDisabled) ? 0.06 : 0.0
        let pressDim: Float = (isPressed && !isDisabled) ? -0.06 : 0.0
        let delta = hoverBoost + pressDim
        let alphaMul: Float = isDisabled ? 0.45 : 1.0

        func shift(_ c: SIMD4<Float>, by d: Float) -> SIMD4<Float> {
            SIMD4<Float>(
                max(0, min(1, c.x + d)),
                max(0, min(1, c.y + d)),
                max(0, min(1, c.z + d)),
                c.w * alphaMul
            )
        }

        func filledButtonInk(for bg: SIMD4<Float>) -> SIMD4<Float> {
            // Apple HIG uses crisp white labels on saturated blue/red/purple fills, switching to dark ink on bright yellow/gold fills.
            let lum = ZeroKitTheme.relativeLuminance(bg)
            return lum > 0.50 ? SIMD4<Float>(0.08, 0.09, 0.11, alphaMul) : SIMD4<Float>(1.0, 1.0, 1.0, alphaMul)
        }

        let textColor: SIMD4<Float>
        switch variant {
        case .primary:
            let fill = shift(pal.accent, by: delta)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            textColor = filledButtonInk(for: pal.accent)
        case .destructive:
            let fill = shift(pal.danger, by: delta)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            textColor = filledButtonInk(for: pal.danger)
        case .secondary:
            let fill = shift(isHovered ? pal.surfaceElevated : pal.surfaceSubtle, by: delta * 0.5)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, border: pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: targetLayer)
            textColor = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
        case .ghost:
            if isHovered || isPressed {
                let fill = SIMD4<Float>(pal.surfaceSubtle.x, pal.surfaceSubtle.y, pal.surfaceSubtle.z, (isPressed ? 0.85 : 0.55) * alphaMul)
                ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            }
            textColor = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
        case .glass:
            ctx.addLiquidGlass(
                rectPt,
                radiusPt: radius,
                tint: pal.glassTint,
                border: pal.glassBorder,
                borderWidthPt: 0.75,
                strength: ctx.themeGlassStrength(isHovered ? 1.1 : 1.0),
                clipPt: clipPt,
                layer: targetLayer
            )
            textColor = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
        }

        let fontSize: CGFloat = 12.5
        let symW: CGFloat = symbol != nil ? 16 : 0
        let availTextW = max(0, rectPt.width - 16 - symW)
        let textW = min(availTextW, ctx.measureWidth(title, role: .medium, sizePt: fontSize))
        let contentW = textW + symW
        let startX = max(rectPt.minX + 8, rectPt.midX - contentW * 0.5)
        let btnClip = clipPt.map { $0.intersection(rectPt) } ?? rectPt
        if let sym = symbol {
            ctx.drawSymbol(
                sym,
                centerXPt: Float(startX + 6),
                centerYPt: Float(rectPt.midY),
                pointSize: 12,
                role: .semibold,
                color: textColor,
                clipPt: btnClip,
                layer: targetLayer
            )
        }
        let lineH = CGFloat(ctx.lineHeightPt(role: .medium, sizePt: fontSize, multiplier: 1.15))
        if availTextW >= 8 {
            ctx.drawText(
                title,
                xPt: Float(startX + symW),
                yPt: Float(rectPt.midY - lineH * 0.5 + 1),
                role: .medium,
                sizePt: fontSize,
                color: textColor,
                maxWidthPt: availTextW,
                clipPt: btnClip,
                layer: targetLayer,
                applyTextScale: true
            )
        }

        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .button,
            label: title,
            isFocused: isFocused,
            isEnabled: !isDisabled,
            cursor: isDisabled ? .arrow : .pointingHand
        ))
        return rectPt
    }

    // MARK: - ZKSwitch

    /// Draws a macOS 27 elongated capsule Liquid Glass toggle switch with `ZeroKitOKLab` perceptual color transition and 120 Hz spring thumb.
    @discardableResult
    public static func drawSwitch(
        into ctx: RenderContext,
        state: ZeroKitControlStateStore,
        id: String,
        label: String,
        subtitle: String? = nil,
        isOn: Bool,
        rectPt: CGRect,
        isHovered: Bool = false,
        isFocused: Bool = false,
        isDisabled: Bool = false,
        reduceMotion: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let effReduceMotion = reduceMotion ?? ctx.reduceMotion
        let t = max(0, min(1, state.spring(id: "zk_switch_\(id)", target: isOn ? 1 : 0, stiffness: 520, damping: 36, reduceMotion: effReduceMotion)))

        let switchW: CGFloat = 44
        let switchH: CGFloat = 24
        let trackRect = CGRect(
            x: rectPt.maxX - switchW,
            y: rectPt.midY - switchH * 0.5,
            width: switchW,
            height: switchH
        )
        let labelMaxW = max(0, trackRect.minX - rectPt.minX - 12)
        let alphaMul: Float = isDisabled ? 0.45 : 1.0
        let primaryCol = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)

        if labelMaxW >= 8 {
            if let sub = subtitle, !sub.isEmpty {
                ctx.drawText(label, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY - 14), role: .medium, sizePt: 13, color: primaryCol, maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer)
                ctx.drawText(sub, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY + 2), role: .regular, sizePt: 11, color: pal.textSecondary, maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer)
            } else {
                ctx.drawText(label, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY - 8), role: .medium, sizePt: 13, color: primaryCol, maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer)
            }
        }

        let offTrack = pal.isLight
            ? SIMD4<Float>(0.78, 0.79, 0.82, 0.92 * alphaMul)
            : SIMD4<Float>(0.26, 0.27, 0.30, 0.92 * alphaMul)
        let onTrack = SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, alphaMul)
        let trackColor = ZeroKitOKLab.lerpRGBA(offTrack, onTrack, t: t)
        let trackBorder = isHovered && !isDisabled ? pal.borderStrong : pal.border
        ctx.addRect(trackRect, radiusPt: Float(switchH * 0.5), fill: trackColor, border: trackBorder, borderWidthPt: 0.6, clipPt: clipPt, layer: targetLayer)

        let inset: CGFloat = 2
        let knobH = switchH - inset * 2
        let knobW: CGFloat = knobH + 4
        let travel = switchW - inset * 2 - knobW
        let knobRect = CGRect(
            x: trackRect.minX + inset + travel * CGFloat(t),
            y: trackRect.minY + inset,
            width: knobW,
            height: knobH
        )
        ctx.addSoftShadow(knobRect, radiusPt: Float(knobH * 0.5), sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0, 0, 0, 0.22 * alphaMul), clipPt: clipPt, layer: targetLayer)
        ctx.addRect(knobRect, radiusPt: Float(knobH * 0.5), fill: SIMD4(1, 1, 1, 0.98 * alphaMul), clipPt: clipPt, layer: targetLayer)

        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .toggle,
            label: label,
            value: isOn ? "1" : "0",
            isSelected: isOn,
            isFocused: isFocused,
            isEnabled: !isDisabled,
            cursor: isDisabled ? .arrow : .pointingHand
        ))
        return trackRect
    }

    // MARK: - ZKSlider

    /// Canonical knob width for `ZKSlider` so pointer mapping and knob rendering share identical geometry.
    public static let sliderKnobWidthPt: CGFloat = 24

    /// Inverse geometry helper matching `drawSlider` knob travel (`trackWidth - sliderKnobWidthPt`).
    public static func sliderNormalizedValue(forPointerX xPt: CGFloat, trackRect: CGRect, knobWidthPt: CGFloat = sliderKnobWidthPt) -> Float {
        let usable = max(1, trackRect.width - knobWidthPt)
        let halfKnob = knobWidthPt * 0.5
        let raw = (xPt - (trackRect.minX + halfKnob)) / usable
        return Float(max(0.0, min(1.0, raw)))
    }

    /// Draws a macOS 27 continuous/stepped capsule slider with fill track, glass-style elongated knob, and `AXRole.slider`.
    /// Returns the interactive track rect (in points) for pointer drag hit-testing.
    @discardableResult
    public static func drawSlider(
        into ctx: RenderContext,
        id: String,
        label: String,
        value: Float,
        range: ClosedRange<Float> = 0...1,
        rectPt: CGRect,
        valueText: String? = nil,
        isHovered: Bool = false,
        isDragging: Bool = false,
        isFocused: Bool = false,
        isDisabled: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let lo = Double(range.lowerBound)
        let hi = Double(range.upperBound)
        let span = hi - lo
        let safeVal = value.isFinite ? Double(value) : lo
        let norm: Float = (span > 0 && span.isFinite) ? Float(max(0.0, min(1.0, (safeVal - lo) / span))) : 0.0
        let displayText = valueText ?? String(format: "%.0f%%", norm * 100)
        let alphaMul: Float = isDisabled ? 0.45 : 1.0

        let topY = rectPt.minY + 2
        let valW = ctx.measureWidth(displayText, role: .mono, sizePt: 11.5)
        let sliderLabelMaxW = max(0, rectPt.width - valW - 10)
        if sliderLabelMaxW >= 8 {
            ctx.drawText(label, xPt: Float(rectPt.minX), yPt: Float(topY), role: .medium, sizePt: 12.5, color: SIMD4(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul), maxWidthPt: sliderLabelMaxW, clipPt: clipPt, layer: targetLayer, applyTextScale: true)
        }
        ctx.drawText(displayText, xPt: Float(rectPt.maxX - valW), yPt: Float(topY + 1), role: .mono, sizePt: 11.5, color: pal.textSecondary, clipPt: clipPt, layer: targetLayer, applyTextScale: true)

        let trackH: CGFloat = 6
        let knobW: CGFloat = sliderKnobWidthPt
        let knobH: CGFloat = 16
        let trackY = rectPt.maxY - knobH * 0.5 - trackH * 0.5 - 2
        let trackRect = CGRect(x: rectPt.minX, y: trackY, width: rectPt.width, height: trackH)
        let trackBg = pal.isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.12 * alphaMul)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.14 * alphaMul)
        ctx.addRect(trackRect, radiusPt: Float(trackH * 0.5), fill: trackBg, clipPt: clipPt, layer: targetLayer)

        let usable = max(0, trackRect.width - knobW)
        let knobX = trackRect.minX + usable * CGFloat(norm)
        let fillW = max(trackH, (knobX + knobW * 0.5) - trackRect.minX)
        let fillRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: min(trackRect.width, fillW), height: trackH)
        ctx.addRect(fillRect, radiusPt: Float(trackH * 0.5), fill: SIMD4(pal.accent.x, pal.accent.y, pal.accent.z, alphaMul), clipPt: clipPt, layer: targetLayer)

        let knobRect = CGRect(x: knobX, y: trackRect.midY - knobH * 0.5, width: knobW, height: knobH)
        ctx.addSoftShadow(knobRect, radiusPt: Float(knobH * 0.5), sigmaPt: isDragging ? 7 : 4, offsetYPt: 1.5, color: SIMD4(0, 0, 0, 0.24 * alphaMul), clipPt: clipPt, layer: targetLayer)
        let knobFill = SIMD4<Float>(1, 1, 1, (isDragging ? 0.92 : 0.98) * alphaMul)
        ctx.addRect(knobRect, radiusPt: Float(knobH * 0.5), fill: knobFill, border: isHovered || isDragging ? pal.accent : pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: targetLayer)

        let hitRect = CGRect(x: trackRect.minX, y: knobRect.minY - 4, width: trackRect.width, height: knobRect.height + 8)
        ctx.registerHit(HitRegion(
            id: id,
            rectPt: hitRect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .slider,
            label: label,
            value: displayText,
            isFocused: isFocused,
            isEnabled: !isDisabled,
            cursor: isDisabled ? .arrow : .pointingHand,
            numericValue: Double(safeVal),
            numericRange: lo...hi
        ))
        return trackRect
    }

    // MARK: - ZKSegmented

    /// Draws a spring-gliding concentric segmented control registering `AXRole.radioButton` per option (`"\(id)_\(index)"`).
    public static func drawSegmented(
        into ctx: RenderContext,
        state: ZeroKitControlStateStore,
        id: String,
        options: [String],
        selectedIndex: Int,
        rectPt: CGRect,
        hoveredID: String? = nil,
        focusedID: String? = nil,
        reduceMotion: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) {
        guard !options.isEmpty, rectPt.width > 4, rectPt.height > 4 else { return }
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let clampedIdx = max(0, min(options.count - 1, selectedIndex))
        let effReduceMotion = reduceMotion ?? ctx.reduceMotion
        let springPos = max(0, min(Float(options.count - 1), state.spring(id: "zk_seg_\(id)", target: Float(clampedIdx), stiffness: 460, damping: 34, reduceMotion: effReduceMotion)))

        let outerR = min(Float(rectPt.height) * 0.5, ctx.themeRadius(10))
        let pad: CGFloat = 2.5
        let innerR = ZeroKitTheme.concentricRadius(outerPt: outerR, insetPt: Float(pad))
        ctx.addRect(rectPt, radiusPt: outerR, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.6, clipPt: clipPt, layer: targetLayer)

        let segW = max(1, (rectPt.width - pad * 2) / CGFloat(options.count))
        let pillRect = CGRect(
            x: rectPt.minX + pad + segW * CGFloat(springPos),
            y: rectPt.minY + pad,
            width: segW,
            height: max(1, rectPt.height - pad * 2)
        )
        ctx.addSoftShadow(pillRect, radiusPt: innerR, sigmaPt: 3, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.14), clipPt: clipPt, layer: targetLayer)
        ctx.addRect(pillRect, radiusPt: innerR, fill: pal.surfaceElevated, border: pal.border, borderWidthPt: 0.5, clipPt: clipPt, layer: targetLayer)

        let fontSize: CGFloat = 12
        let lineH = CGFloat(ctx.lineHeightPt(role: .medium, sizePt: fontSize, multiplier: 1.15))
        for (i, option) in options.enumerated() {
            let itemID = "\(id)_\(i)"
            let segRect = CGRect(x: rectPt.minX + pad + segW * CGFloat(i), y: rectPt.minY + pad, width: segW, height: pillRect.height)
            let isSel = (i == clampedIdx)
            let isHov = (hoveredID == itemID)
            let textCol = isSel ? pal.textPrimary : (isHov ? pal.textPrimary : pal.textSecondary)
            let availSegW = max(0, segRect.width - 8)
            let tw = min(availSegW, ctx.measureWidth(option, role: isSel ? .semibold : .medium, sizePt: fontSize))
            if availSegW >= 6 {
                let segClip = clipPt.map { $0.intersection(segRect) } ?? segRect
                ctx.drawText(
                    option,
                    xPt: Float(max(segRect.minX + 4, segRect.midX - tw * 0.5)),
                    yPt: Float(segRect.midY - lineH * 0.5 + 1),
                    role: isSel ? .semibold : .medium,
                    sizePt: fontSize,
                    color: textCol,
                    maxWidthPt: availSegW,
                    clipPt: segClip,
                    layer: targetLayer,
                    applyTextScale: true
                )
            }
            ctx.registerHit(HitRegion(
                id: itemID,
                rectPt: segRect,
                clipRectPt: clipPt,
                zOrder: zOrder,
                role: .radioButton,
                label: option,
                groupID: id,
                isSelected: isSel,
                isFocused: focusedID == itemID,
                cursor: .pointingHand,
                focusGroupID: id
            ))
        }
    }

    // MARK: - ZKPopUp

    /// Draws a macOS 27 PopUp menu button with `chevron.up.chevron.down` badge and returns its anchor rect for `openAnchoredGlassMenu`.
    @discardableResult
    public static func drawPopUp(
        into ctx: RenderContext,
        id: String,
        title: String,
        selectedValue: String,
        rectPt: CGRect,
        isHovered: Bool = false,
        isFocused: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let radius = min(Float(rectPt.height) * 0.5, ctx.themeRadius(9))
        let fill = isHovered ? pal.surfaceElevated : pal.surfaceSubtle
        ctx.addRect(rectPt, radiusPt: radius, fill: fill, border: pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: targetLayer)

        let fontSize: CGFloat = 12.5
        let lineH = CGFloat(ctx.lineHeightPt(role: .medium, sizePt: fontSize, multiplier: 1.15))
        ctx.drawText(
            selectedValue,
            xPt: Float(rectPt.minX + 10),
            yPt: Float(rectPt.midY - lineH * 0.5 + 1),
            role: .medium,
            sizePt: fontSize,
            color: pal.textPrimary,
            maxWidthPt: max(20, rectPt.width - 34),
            clipPt: clipPt,
            layer: targetLayer,
            applyTextScale: true
        )
        ctx.drawSymbol(
            "chevron.up.chevron.down",
            centerXPt: Float(rectPt.maxX - 13),
            centerYPt: Float(rectPt.midY),
            pointSize: 10.5,
            role: .semibold,
            color: pal.textSecondary,
            clipPt: clipPt,
            layer: targetLayer
        )
        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .popUpButton,
            label: title,
            value: selectedValue,
            isFocused: isFocused,
            cursor: .pointingHand
        ))
        return rectPt
    }

    // MARK: - ZKDisclosure

    /// Draws a 120 Hz spring-animated disclosure card (`withClip` + `withOpacity` body reveal) and returns the current resolved card height.
    @discardableResult
    public static func drawDisclosure(
        into ctx: RenderContext,
        state: ZeroKitControlStateStore,
        id: String,
        title: String,
        subtitle: String? = nil,
        isExpanded: Bool,
        originPt: CGPoint,
        widthPt: CGFloat,
        headerHeightPt: CGFloat = 40,
        expandedBodyHeightPt: CGFloat,
        isHovered: Bool = false,
        isFocused: Bool = false,
        reduceMotion: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25,
        body: (_ bodyRectPt: CGRect) -> Void
    ) -> CGFloat {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let effReduceMotion = reduceMotion ?? ctx.reduceMotion
        let t = max(0, min(1, state.spring(id: "zk_disc_\(id)", target: isExpanded ? 1 : 0, stiffness: 360, damping: 32, reduceMotion: effReduceMotion)))
        let totalH = headerHeightPt + expandedBodyHeightPt * CGFloat(t)
        let cardRect = CGRect(x: originPt.x, y: originPt.y, width: widthPt, height: totalH)
        drawCard(into: ctx, rectPt: cardRect, cornerRadiusPt: 12, clipPt: clipPt, layer: targetLayer)

        let headerRect = CGRect(x: originPt.x, y: originPt.y, width: widthPt, height: headerHeightPt)
        if isHovered {
            ctx.addRect(headerRect.insetBy(dx: 2, dy: 2), radiusPt: ctx.themeRadius(10), fill: SIMD4(pal.surfaceSubtle.x, pal.surfaceSubtle.y, pal.surfaceSubtle.z, 0.55), clipPt: clipPt, layer: targetLayer)
        }
        ctx.drawText(title, xPt: Float(headerRect.minX + 12), yPt: Float(headerRect.midY - (subtitle != nil ? 12 : 7)), role: .semibold, sizePt: 13, color: pal.textPrimary, maxWidthPt: max(40, widthPt - 44), clipPt: clipPt, layer: targetLayer)
        if let sub = subtitle {
            ctx.drawText(sub, xPt: Float(headerRect.minX + 12), yPt: Float(headerRect.midY + 2), role: .regular, sizePt: 11, color: pal.textSecondary, maxWidthPt: max(40, widthPt - 44), clipPt: clipPt, layer: targetLayer)
        }
        ctx.drawSymbol(
            isExpanded ? "chevron.down" : "chevron.right",
            centerXPt: Float(headerRect.maxX - 18),
            centerYPt: Float(headerRect.midY),
            pointSize: 11,
            role: .semibold,
            color: pal.textSecondary,
            clipPt: clipPt,
            layer: targetLayer
        )
        ctx.registerHit(HitRegion(
            id: id,
            rectPt: headerRect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .disclosure,
            label: title,
            value: isExpanded ? "Expanded" : "Collapsed",
            isSelected: isExpanded,
            isFocused: isFocused,
            cursor: .pointingHand,
            isExpanded: isExpanded
        ))

        if t > 0.02 {
            let bodyClip = CGRect(x: originPt.x, y: headerRect.maxY, width: widthPt, height: max(0, totalH - headerHeightPt))
            let combinedClip = clipPt.map { $0.intersection(bodyClip) } ?? bodyClip
            let bodyRect = CGRect(x: originPt.x + 12, y: headerRect.maxY + 4, width: max(20, widthPt - 24), height: max(0, expandedBodyHeightPt - 10))
            ctx.withClip(combinedClip) {
                ctx.withOpacity(t) {
                    body(bodyRect)
                }
            }
        }
        return totalH
    }

    // MARK: - ZKTextField

    /// Draws a pure-Metal single-line or multiline text input backed by `TextEditorState`
    /// (placeholder, multi-line wrapping, selection highlight, IME underlines, caret, focus border, `AXRole`).
    @discardableResult
    public static func drawTextField(
        into ctx: RenderContext,
        id: String,
        editor: TextEditorState,
        placeholder: String = "",
        label: String? = nil,
        rectPt: CGRect,
        multiline: Bool = false,
        fontSizePt: CGFloat = 13,
        fontRole: FontRole = .regular,
        isFocused: Bool = false,
        isHovered: Bool = false,
        isEnabled: Bool = true,
        caretVisible: Bool = true,
        role: AXRole? = nil,
        isSecure: Bool = false,
        redactInInspector: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> TextEditorLayout {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let effectiveMultiline = multiline && !isSecure
        let radius = ctx.themeRadius(effectiveMultiline ? 10 : 8)
        let border = isFocused ? pal.accent : (isHovered ? pal.borderStrong : pal.border)
        let borderW: Float = isFocused ? 1.5 : 0.75
        let alphaMul: Float = isEnabled ? 1.0 : 0.5
        ctx.addRect(rectPt, radiusPt: radius, fill: pal.surfaceSubtle, border: border, borderWidthPt: borderW, opacity: alphaMul, clipPt: clipPt, layer: targetLayer)

        let padX: CGFloat = 10
        let padY: CGFloat = effectiveMultiline ? 8 : 4
        let innerRect = CGRect(x: rectPt.minX + padX, y: rectPt.minY + padY, width: max(12, rectPt.width - padX * 2), height: max(12, rectPt.height - padY * 2))
        let scaledFontSize = CGFloat(ctx.scaledPt(Float(fontSizePt)))
        let lineH = ctx.lineHeightPt(role: fontRole, sizePt: fontSizePt, multiplier: effectiveMultiline ? 1.35 : 1.2)
        let displayText = isSecure ? String(repeating: "•", count: editor.text.utf16.count) : editor.text
        let layout = TextEditorLayout.compute(
            text: displayText,
            atlas: ctx.atlas,
            role: fontRole,
            fontSizePt: scaledFontSize,
            lineHeightPt: lineH,
            maxWidthPt: Float(innerRect.width),
            multiline: effectiveMultiline
        )

        let textClip = clipPt.map { $0.intersection(innerRect) } ?? innerRect
        let scrollOffsetX = CGFloat(editor.scrollX.isFinite ? max(0, editor.scrollX) : 0)
        let scrollOffsetY = CGFloat(effectiveMultiline && editor.scrollY.isFinite ? max(0, editor.scrollY) : 0)
        let textOriginX = innerRect.minX - scrollOffsetX
        let textOriginY: CGFloat = effectiveMultiline ? (innerRect.minY - scrollOffsetY) : (rectPt.midY - CGFloat(lineH) * 0.5 + 1)
        if displayText.isEmpty && !placeholder.isEmpty {
            ctx.drawText(placeholder, xPt: Float(innerRect.minX), yPt: Float(textOriginY), role: fontRole, sizePt: fontSizePt, color: pal.textMuted, maxWidthPt: innerRect.width, clipPt: textClip, layer: targetLayer, applyTextScale: true)
        } else {
            // Selection highlight(s)
            if isFocused, !editor.selectionUTF16.isEmpty {
                let selFill = SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, 0.28)
                for line in layout.lines {
                    let lo = max(line.utf16Range.lowerBound, editor.selectionUTF16.lowerBound)
                    let hi = min(line.utf16Range.upperBound, editor.selectionUTF16.upperBound)
                    guard hi > lo else { continue }
                    let x0 = ctx.atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: fontRole, sizePt: scaledFontSize)
                    let x1 = ctx.atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: fontRole, sizePt: scaledFontSize)
                    let selRect = CGRect(
                        x: textOriginX + min(x0, x1),
                        y: textOriginY + CGFloat(line.yPt),
                        width: max(2, abs(x1 - x0)),
                        height: CGFloat(line.heightPt)
                    )
                    ctx.addRect(selRect, radiusPt: 2, fill: selFill, clipPt: textClip, layer: targetLayer)
                }
            }
            for line in layout.lines {
                let ly = textOriginY + CGFloat(line.yPt)
                if ly + CGFloat(line.heightPt) < innerRect.minY - 8 || ly > innerRect.maxY + 8 { continue }
                if !line.text.isEmpty {
                    ctx.drawText(line.text, xPt: Float(textOriginX), yPt: Float(ly), role: fontRole, sizePt: fontSizePt, color: pal.textPrimary, clipPt: textClip, layer: targetLayer, applyTextScale: true)
                }
            }

            // IME marked text multi-clause underlines (never shown on secure fields)
            if !isSecure, isFocused, let marked = editor.markedRangeUTF16, !marked.isEmpty {
                let clauses: [(range: Range<Int>, active: Bool)] = editor.markedClauses.isEmpty
                    ? [(marked, true)]
                    : editor.markedClauses.map { ((marked.lowerBound + $0.relativeUTF16Range.lowerBound)..<(marked.lowerBound + $0.relativeUTF16Range.upperBound), $0.isActive) }
                for clause in clauses {
                    let thick: CGFloat = clause.active ? 2.0 : 1.0
                    let col = clause.active ? pal.accent : SIMD4<Float>(pal.textSecondary.x, pal.textSecondary.y, pal.textSecondary.z, 0.6)
                    for line in layout.lines {
                        let lo = max(line.utf16Range.lowerBound, clause.range.lowerBound)
                        let hi = min(line.utf16Range.upperBound, clause.range.upperBound)
                        guard hi > lo else { continue }
                        let x0 = ctx.atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: fontRole, sizePt: scaledFontSize)
                        let x1 = ctx.atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: fontRole, sizePt: scaledFontSize)
                        let ul = CGRect(
                            x: textOriginX + min(x0, x1),
                            y: textOriginY + CGFloat(line.yPt + line.heightPt) - thick,
                            width: max(2, abs(x1 - x0)),
                            height: thick
                        )
                        ctx.addRect(ul, radiusPt: 0.5, fill: col, clipPt: textClip, layer: targetLayer)
                    }
                }
            }
        }

        // Caret
        if isFocused && isEnabled && caretVisible && editor.selectionUTF16.isEmpty {
            let caretPt = layout.caretPoint(forUTF16: editor.caretUTF16, atlas: ctx.atlas)
            let worldCaret = CGRect(
                x: textOriginX + CGFloat(caretPt.xPt),
                y: textOriginY + CGFloat(caretPt.yPt),
                width: 1.5,
                height: max(12, CGFloat(lineH))
            )
            ctx.addRect(worldCaret, radiusPt: 0.75, fill: pal.accent, clipPt: textClip, layer: targetLayer)
        }

        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: role ?? (effectiveMultiline ? .textArea : .textField),
            label: label ?? (placeholder.isEmpty ? id : placeholder),
            value: displayText,
            isFocused: isFocused,
            isEnabled: isEnabled,
            cursor: isEnabled ? .iBeam : .arrow,
            isSecure: isSecure,
            redactInInspector: redactInInspector
        ))
        return layout
    }

    /// Renders a registered single-line or multiline field from a `TextFieldGroup`, automatically recording
    /// its frame & `TextEditorLayout` for multi-field IME, VoiceOver, and secure / inspector-redacted AX projections.
    @discardableResult
    public static func drawTextField(
        into ctx: RenderContext,
        group: TextFieldGroup,
        id: String,
        rectPt: CGRect,
        isHovered: Bool = false,
        caretVisible: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> TextEditorLayout? {
        guard let desc = group.descriptor(for: id),
              let editor = group.editorState(for: id) else { return nil }
        let layout = drawTextField(
            into: ctx,
            id: id,
            editor: editor,
            placeholder: desc.placeholder,
            label: desc.label,
            rectPt: rectPt,
            multiline: desc.multiline,
            fontSizePt: desc.fontSizePt,
            fontRole: desc.fontRole,
            isFocused: group.focusedFieldID == id,
            isHovered: isHovered,
            isEnabled: desc.isEnabled,
            caretVisible: caretVisible,
            role: desc.axRole,
            isSecure: desc.isSecure,
            redactInInspector: desc.redactInInspector,
            clipPt: clipPt,
            layer: layer,
            zOrder: zOrder
        )
        group.recordRenderedLayout(id: id, rectPt: rectPt, layout: layout)
        return layout
    }
}
