import CoreGraphics
import Foundation

/// Pure-`ZeroKitCore` magnetic alignment & smart-guide solver (Figma / tldraw style).
///
/// Given a moving or resizing target rectangle and a list of candidate sibling rectangles,
/// computes the nearest horizontal and vertical alignment snaps (left/center/right, top/middle/bottom)
/// within `thresholdWorldPt` and emits exact line segments for rendering crisp GPU alignment guides.
/// Compatibility alias for `SnapEngine`.
public typealias ZeroKitSnapEngine = SnapEngine

public enum SnapEngine {
    public enum Axis: Sendable, Equatable {
        case vertical   // constant X (snaps left/centerX/right)
        case horizontal // constant Y (snaps top/centerY/bottom)
    }

    public struct Guide: Sendable, Equatable {
        public let axis: Axis
        public let positionWorldPt: CGFloat
        public let spanMinWorldPt: CGFloat
        public let spanMaxWorldPt: CGFloat

        public init(axis: Axis, positionWorldPt: CGFloat, spanMinWorldPt: CGFloat, spanMaxWorldPt: CGFloat) {
            self.axis = axis
            self.positionWorldPt = positionWorldPt
            self.spanMinWorldPt = spanMinWorldPt
            self.spanMaxWorldPt = spanMaxWorldPt
        }
    }

    public struct SnapResult: Sendable, Equatable {
        public let snappedRect: CGRect
        public let deltaX: CGFloat
        public let deltaY: CGFloat
        public let guides: [Guide]

        public init(snappedRect: CGRect, deltaX: CGFloat, deltaY: CGFloat, guides: [Guide]) {
            self.snappedRect = snappedRect
            self.deltaX = deltaX
            self.deltaY = deltaY
            self.guides = guides
        }
    }

    /// Snaps a moving rectangle (`candidateRect`) against `targets` on both X and Y independently.
    ///
    /// - Parameters:
    ///   - candidateRect: Unsnapped moving bounds in world coordinates.
    ///   - targets: Sibling rectangles to align against (caller excludes moving items).
    ///   - thresholdWorldPt: Maximum snap distance in world coordinates (e.g. `6.0 / CGFloat(camera.zoom)`).
    ///   - gridStepWorldPt: Optional fallback grid pitch (`> 0`) used only on an axis with no object alignment.
    public static func snapMove(
        candidateRect rawRect: CGRect,
        targets: [CGRect],
        thresholdWorldPt: CGFloat,
        gridStepWorldPt: CGFloat? = nil
    ) -> SnapResult {
        let rect = rawRect.standardized
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              thresholdWorldPt.isFinite, thresholdWorldPt > 0 else {
            return SnapResult(snappedRect: rect, deltaX: 0, deltaY: 0, guides: [])
        }

        let cXs: [CGFloat] = [rect.minX, rect.midX, rect.maxX]
        let cYs: [CGFloat] = [rect.minY, rect.midY, rect.maxY]

        var bestDX: CGFloat? = nil
        var bestDistX = thresholdWorldPt.nextUp
        var bestSnapXPos: CGFloat = 0

        var bestDY: CGFloat? = nil
        var bestDistY = thresholdWorldPt.nextUp
        var bestSnapYPos: CGFloat = 0

        for tRaw in targets {
            let t = tRaw.standardized
            guard !t.isNull, !t.isEmpty,
                  t.origin.x.isFinite, t.origin.y.isFinite,
                  t.size.width.isFinite, t.size.height.isFinite else { continue }

            let tXs: [CGFloat] = [t.minX, t.midX, t.maxX]
            for cx in cXs {
                for tx in tXs {
                    let dx = tx - cx
                    let adx = abs(dx)
                    if adx < bestDistX {
                        bestDistX = adx
                        bestDX = dx
                        bestSnapXPos = tx
                    }
                }
            }

            let tYs: [CGFloat] = [t.minY, t.midY, t.maxY]
            for cy in cYs {
                for ty in tYs {
                    let dy = ty - cy
                    let ady = abs(dy)
                    if ady < bestDistY {
                        bestDistY = ady
                        bestDY = dy
                        bestSnapYPos = ty
                    }
                }
            }
        }

        // Optional grid snap fallback if an axis didn't match any sibling object
        var finalDX = bestDX ?? 0
        var finalDY = bestDY ?? 0
        if bestDX == nil, let g = gridStepWorldPt, g.isFinite, g > 0 {
            let snappedX = (rect.minX / g).rounded() * g
            let dx = snappedX - rect.minX
            if abs(dx) <= thresholdWorldPt { finalDX = dx }
        }
        if bestDY == nil, let g = gridStepWorldPt, g.isFinite, g > 0 {
            let snappedY = (rect.minY / g).rounded() * g
            let dy = snappedY - rect.minY
            if abs(dy) <= thresholdWorldPt { finalDY = dy }
        }

        let snapped = rect.offsetBy(dx: finalDX, dy: finalDY)
        var guides: [Guide] = []
        let eps: CGFloat = 0.5

        if bestDX != nil {
            var spanMinY = snapped.minY
            var spanMaxY = snapped.maxY
            for tRaw in targets {
                let t = tRaw.standardized
                guard !t.isNull, !t.isEmpty else { continue }
                if abs(t.minX - bestSnapXPos) <= eps || abs(t.midX - bestSnapXPos) <= eps || abs(t.maxX - bestSnapXPos) <= eps {
                    spanMinY = min(spanMinY, t.minY)
                    spanMaxY = max(spanMaxY, t.maxY)
                }
            }
            guides.append(Guide(axis: .vertical, positionWorldPt: bestSnapXPos, spanMinWorldPt: spanMinY - 12, spanMaxWorldPt: spanMaxY + 12))
        }

        if bestDY != nil {
            var spanMinX = snapped.minX
            var spanMaxX = snapped.maxX
            for tRaw in targets {
                let t = tRaw.standardized
                guard !t.isNull, !t.isEmpty else { continue }
                if abs(t.minY - bestSnapYPos) <= eps || abs(t.midY - bestSnapYPos) <= eps || abs(t.maxY - bestSnapYPos) <= eps {
                    spanMinX = min(spanMinX, t.minX)
                    spanMaxX = max(spanMaxX, t.maxX)
                }
            }
            guides.append(Guide(axis: .horizontal, positionWorldPt: bestSnapYPos, spanMinWorldPt: spanMinX - 12, spanMaxWorldPt: spanMaxX + 12))
        }

        return SnapResult(snappedRect: snapped, deltaX: finalDX, deltaY: finalDY, guides: guides)
    }

    /// Snaps a single moving edge (for live 8-handle resize) against sibling edges on that axis.
    public static func snapEdge(
        valueWorldPt value: CGFloat,
        axis: Axis,
        targets: [CGRect],
        thresholdWorldPt: CGFloat,
        activeSpanMin: CGFloat,
        activeSpanMax: CGFloat
    ) -> (snappedValue: CGFloat, guide: Guide?) {
        guard value.isFinite, thresholdWorldPt.isFinite, thresholdWorldPt > 0 else {
            return (value, nil)
        }
        var bestVal: CGFloat? = nil
        var bestDist = thresholdWorldPt

        for tRaw in targets {
            let t = tRaw.standardized
            guard !t.isNull, !t.isEmpty else { continue }
            let coords: [CGFloat] = (axis == .vertical) ? [t.minX, t.midX, t.maxX] : [t.minY, t.midY, t.maxY]
            for c in coords {
                let d = abs(c - value)
                if d <= bestDist {
                    bestDist = d
                    bestVal = c
                }
            }
        }
        guard let snapped = bestVal else { return (value, nil) }
        var sMin = activeSpanMin
        var sMax = activeSpanMax
        let eps: CGFloat = 0.5
        for tRaw in targets {
            let t = tRaw.standardized
            guard !t.isNull, !t.isEmpty else { continue }
            if axis == .vertical {
                if abs(t.minX - snapped) <= eps || abs(t.midX - snapped) <= eps || abs(t.maxX - snapped) <= eps {
                    sMin = min(sMin, t.minY); sMax = max(sMax, t.maxY)
                }
            } else {
                if abs(t.minY - snapped) <= eps || abs(t.midY - snapped) <= eps || abs(t.maxY - snapped) <= eps {
                    sMin = min(sMin, t.minX); sMax = max(sMax, t.maxX)
                }
            }
        }
        return (snapped, Guide(axis: axis, positionWorldPt: snapped, spanMinWorldPt: sMin - 12, spanMaxWorldPt: sMax + 12))
    }
}
