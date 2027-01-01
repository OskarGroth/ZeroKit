import CoreGraphics
import Foundation
import ZeroKitCore
import simd

public extension RenderContext {
    /// Compact pill badge (for status indicators, 0Hz idle, GPU ms, etc.)
    @discardableResult
    func badge(
        text: String,
        xPt: Float,
        yPt: Float,
        color: SIMD4<Float>,
        bgAlpha: Float = 0.16,
        fontSizePt: CGFloat = 11,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) -> Float {
        let tw = Float(atlas.measureWidth(text: text, role: .semibold, sizePt: fontSizePt))
        let w = tw + 14
        let h: Float = Float(fontSizePt) + 9
        let rect = CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(w), height: CGFloat(h))
        addRect(
            rect,
            radiusPt: h * 0.5,
            fill: SIMD4<Float>(color.x, color.y, color.z, bgAlpha),
            border: SIMD4<Float>(color.x, color.y, color.z, 0.35),
            borderWidthPt: 0.6,
            clipPt: clipPt,
            layer: layer
        )
        drawText(text, xPt: xPt + 7, yPt: yPt + 3.5, role: .semibold, sizePt: fontSizePt, color: color, clipPt: clipPt, layer: layer)
        return w
    }
}
