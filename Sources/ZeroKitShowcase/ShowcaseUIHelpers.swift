import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitRecipes
import simd

/// Showcase-only benchmark & historical UI helper extensions (kept out of `ZeroKitCore` and `ZeroKitRecipes`).
public extension RenderContext {
    /// Renders a live frame-time sparkline bar chart directly on GPU (for Metal vs SwiftUI benchmarks).
    func sparkline(
        rect: CGRect,
        samplesMs: [Double],
        budgetMs: Double = 8.33,
        maxScaleMs: Double = 24.0,
        accent: SIMD4<Float>,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        addRect(rect, radiusPt: 8, fill: palette.surfaceSubtle, border: palette.border, borderWidthPt: 0.75, clipPt: clipPt, layer: layer)
        let pad: CGFloat = 6
        let inner = rect.insetBy(dx: pad, dy: pad)
        guard inner.width > 8, inner.height > 8 else { return }

        // 120Hz (8.33ms) reference line
        let budgetFrac = CGFloat(min(1.0, budgetMs / max(1.0, maxScaleMs)))
        let budgetY = inner.maxY - inner.height * budgetFrac
        addRect(
            CGRect(x: inner.minX, y: budgetY, width: inner.width, height: 1),
            fill: SIMD4<Float>(palette.good.x, palette.good.y, palette.good.z, 0.45),
            clipPt: clipPt,
            layer: layer
        )

        guard !samplesMs.isEmpty else { return }
        let count = samplesMs.count
        let barW = max(1.5, (inner.width - CGFloat(count - 1)) / CGFloat(count))
        for (i, ms) in samplesMs.enumerated() {
            let frac = CGFloat(min(1.0, max(0.03, ms / max(1.0, maxScaleMs))))
            let h = inner.height * frac
            let x = inner.minX + CGFloat(i) * (barW + 1.0)
            let y = inner.maxY - h
            let barCol = ms > 16.67 ? palette.danger : (ms > budgetMs ? palette.warn : accent)
            addRect(
                CGRect(x: x, y: y, width: barW, height: h),
                radiusPt: 1.0,
                fill: barCol,
                clipPt: clipPt,
                layer: layer
            )
        }
    }
}
