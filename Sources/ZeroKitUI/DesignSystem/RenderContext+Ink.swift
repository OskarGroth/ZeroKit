import CoreGraphics
import Foundation
import ZeroKitCore
import simd

// MARK: - Atomic Ink & Measured Label Ergonomics

public extension RenderContext {
    /// Draws a single line using an atomic `Ink` (color + vibrancy paired inseparably).
    @discardableResult
    func drawText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        role: FontRole = .regular,
        sizePt: CGFloat = 13,
        trackingPt: Float = 0,
        ink: Ink,
        opacity: Float = 1.0,
        maxWidthPt: CGFloat? = nil,
        isRTL: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        applyTextScale: Bool = true
    ) -> Float {
        drawText(
            text,
            xPt: xPt,
            yPt: yPt,
            role: role,
            sizePt: sizePt,
            trackingPt: trackingPt,
            color: ink.color,
            opacity: opacity,
            maxWidthPt: maxWidthPt,
            isRTL: isRTL,
            clipPt: clipPt,
            layer: layer,
            vibrancy: ink.vibrancy,
            applyTextScale: applyTextScale
        )
    }

    /// Draws a single line using a `FontDescriptor` and an atomic `Ink` value.
    @discardableResult
    func drawText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        font descriptor: FontDescriptor,
        sizePt: CGFloat = 13,
        trackingPt: Float = 0,
        ink: Ink,
        opacity: Float = 1.0,
        isRTL: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        applyTextScale: Bool = true
    ) -> Float {
        drawText(
            text,
            xPt: xPt,
            yPt: yPt,
            font: descriptor,
            sizePt: sizePt,
            trackingPt: trackingPt,
            color: ink.color,
            opacity: opacity,
            isRTL: isRTL,
            clipPt: clipPt,
            layer: layer,
            vibrancy: ink.vibrancy,
            applyTextScale: applyTextScale
        )
    }

    /// Draws a single line using a semantic `TextStyle` and atomic `Ink`.
    @discardableResult
    func drawText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        style: TextStyle,
        ink: Ink,
        opacity: Float = 1.0,
        maxWidthPt: CGFloat? = nil,
        isRTL: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) -> Float {
        drawText(
            text,
            xPt: xPt,
            yPt: yPt,
            role: style.role,
            sizePt: style.sizePt,
            trackingPt: style.trackingPt,
            color: ink.color,
            opacity: opacity,
            maxWidthPt: maxWidthPt,
            isRTL: isRTL,
            clipPt: clipPt,
            layer: layer,
            vibrancy: ink.vibrancy,
            applyTextScale: style.applyTextScale
        )
    }

    /// Draws wrapped multi-line text using an atomic `Ink`.
    @discardableResult
    func drawWrappedText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        maxWidthPt: Float,
        role: FontRole = .regular,
        sizePt: CGFloat = 13,
        lineSpacingPt: Float = 4,
        maxLines: Int = 0,
        trackingPt: Float = 0,
        ink: Ink,
        opacity: Float = 1.0,
        alignRight: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        applyTextScale: Bool = true
    ) -> Float {
        drawWrappedText(
            text,
            xPt: xPt,
            yPt: yPt,
            maxWidthPt: maxWidthPt,
            role: role,
            sizePt: sizePt,
            lineSpacingPt: lineSpacingPt,
            maxLines: maxLines,
            trackingPt: trackingPt,
            color: ink.color,
            opacity: opacity,
            alignRight: alignRight,
            clipPt: clipPt,
            layer: layer,
            vibrancy: ink.vibrancy,
            applyTextScale: applyTextScale
        )
    }

    /// Draws an SF Symbol using an atomic `Ink` (color + vibrancy paired inseparably).
    @discardableResult
    func drawSymbol(
        _ name: String,
        centerXPt: Float,
        centerYPt: Float,
        pointSize: CGFloat = 14,
        drawScale: Float = 1.0,
        role: FontRole = .medium,
        ink: Ink,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        renderingMode: CanvasSymbolRenderingMode = .monochrome
    ) -> Bool {
        drawSymbol(
            name,
            centerXPt: centerXPt,
            centerYPt: centerYPt,
            pointSize: pointSize,
            drawScale: drawScale,
            role: role,
            color: ink.color,
            opacity: opacity,
            clipPt: clipPt,
            layer: layer,
            vibrancy: ink.vibrancy,
            renderingMode: renderingMode
        )
    }

    /// Measures, optically centers vertically, aligns horizontally, clips, and draws a single-line label inside `rectPt`.
    /// Eliminates ad-hoc `rect.midY - N` / `rect.minY + N` centering math and ensures `measureWidth`,
    /// `centeredTextOriginY`, and `drawText` share identical `TextStyle` and Dynamic Type scaling.
    @discardableResult
    func drawLabel(
        _ text: String,
        in rectPt: CGRect,
        style: TextStyle = .controlLabel,
        ink: Ink,
        alignment: LabelAlignment = .leading,
        horizontalInsetPt: CGFloat = 0,
        opacity: Float = 1.0,
        isRTL: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) -> Float {
        drawLabel(
            text,
            in: rectPt,
            role: style.role,
            sizePt: style.sizePt,
            trackingPt: style.trackingPt,
            ink: ink,
            alignment: alignment,
            horizontalInsetPt: horizontalInsetPt,
            opacity: opacity,
            isRTL: isRTL,
            clipPt: clipPt,
            layer: layer,
            applyTextScale: style.applyTextScale
        )
    }

    /// Measures, optically centers vertically, aligns horizontally, clips, and draws a single-line label inside `rectPt`.
    @discardableResult
    func drawLabel(
        _ text: String,
        in rectPt: CGRect,
        role: FontRole = .regular,
        sizePt: CGFloat = 13,
        trackingPt: Float = 0,
        ink: Ink,
        alignment: LabelAlignment = .leading,
        horizontalInsetPt: CGFloat = 0,
        opacity: Float = 1.0,
        isRTL: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        applyTextScale: Bool = true
    ) -> Float {
        guard !text.isEmpty, rectPt.width > 1, rectPt.height > 1 else { return 0 }
        let availW = max(0, rectPt.width - horizontalInsetPt * 2)
        guard availW > 4 else { return 0 }
        let measuredW = min(availW, measureWidth(text, role: role, sizePt: sizePt, trackingPt: trackingPt, applyTextScale: applyTextScale))
        let effectiveRTL = isRTL ?? self.isRTL
        let xPt: CGFloat
        switch alignment {
        case .leading:
            xPt = effectiveRTL
                ? (rectPt.maxX - horizontalInsetPt - measuredW)
                : (rectPt.minX + horizontalInsetPt)
        case .center:
            xPt = rectPt.midX - measuredW * 0.5
        case .trailing:
            xPt = effectiveRTL
                ? (rectPt.minX + horizontalInsetPt)
                : (rectPt.maxX - horizontalInsetPt - measuredW)
        }
        let yPt = centeredTextOriginY(text: text, centerYPt: rectPt.midY, role: role, sizePt: sizePt, applyTextScale: applyTextScale)
        let effClip = clipPt.map { $0.intersection(rectPt) } ?? rectPt
        return drawText(
            text,
            xPt: Float(xPt),
            yPt: yPt,
            role: role,
            sizePt: sizePt,
            trackingPt: trackingPt,
            color: ink.color,
            opacity: opacity,
            maxWidthPt: availW,
            isRTL: isRTL,
            clipPt: effClip,
            layer: layer,
            vibrancy: ink.vibrancy,
            applyTextScale: applyTextScale
        )
    }
}
