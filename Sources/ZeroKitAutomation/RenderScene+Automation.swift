import CoreGraphics
import Foundation
import ZeroKitCore

// MARK: - Automated Inspection, Ghost-Click Diagnostics & JSON Scene Dump

public extension RenderScene {
    /// Typed machine-readable refusal codes for automated inspection and testing.
    enum AgentRefusalCode: String, Codable, Equatable, Hashable, Sendable {
        case elementNotFound
        case ambiguousElement
        case targetCovered
        case elementNotHittable
        case targetDisabled
        case invalidArguments
        case noActiveTextEditor
        case keyNotHandled
        case unsupportedOp
    }

    /// Result of resolving a semantic target identifier (`id` or `actionID`) within a set of hit regions.
    enum TargetResolution: Sendable {
        case resolved(HitRegion, index: Int)
        case notFound
        case ambiguous(matchCount: Int, matchedIDs: [String])
    }

    /// Resolves `targetID` deterministically: prefers exact `id` match; falls back to `actionID` only
    /// when no `id` matches. Refuses ambiguous duplicates instead of silently picking `.first` or `.last`.
    static func resolveTarget(in regions: [HitRegion], id targetID: String) -> TargetResolution {
        var exactIndices: [Int] = []
        for (i, r) in regions.enumerated() where r.id == targetID {
            exactIndices.append(i)
        }
        if exactIndices.count == 1 {
            let idx = exactIndices[0]
            return .resolved(regions[idx], index: idx)
        }
        if exactIndices.count > 1 {
            return .ambiguous(matchCount: exactIndices.count, matchedIDs: exactIndices.map { regions[$0].id })
        }
        var actionIndices: [Int] = []
        for (i, r) in regions.enumerated() where r.actionID == targetID {
            actionIndices.append(i)
        }
        if actionIndices.count == 1 {
            let idx = actionIndices[0]
            return .resolved(regions[idx], index: idx)
        }
        if actionIndices.count > 1 {
            return .ambiguous(matchCount: actionIndices.count, matchedIDs: actionIndices.map { regions[$0].id })
        }
        return .notFound
    }

    /// Structured Agent Ghost-Click diagnostic explaining why a click at `pointPt` succeeded or
    /// was intercepted by another region (higher z-order, disabled, or clipped).
    struct GhostClickDiagnostic: Codable, Sendable {
        public let target: String
        public let pointPt: [Double]
        public let visible: Bool
        public let enabled: Bool
        public let reachable: Bool
        public let actualWinner: String?
        public let interceptedBy: String?
        public let reason: String
        public let candidateCount: Int

        /// Stable machine-readable refusal code (`nil` when `reachable == true`).
        public var refusalCode: AgentRefusalCode? {
            guard !reachable else { return nil }
            switch reason {
            case "targetNotInScene":
                return .elementNotFound
            case "ambiguousElement":
                return .ambiguousElement
            case "targetDisabled":
                return .targetDisabled
            case "higherZOrder":
                return .targetCovered
            case "targetNotInteractive", "pointOutsideTargetBounds", "clippedByAncestor", "clippedOutOfViewport":
                return .elementNotHittable
            default:
                return .elementNotHittable
            }
        }

        public init(
            target: String,
            pointPt: [Double],
            visible: Bool,
            enabled: Bool,
            reachable: Bool,
            actualWinner: String?,
            interceptedBy: String?,
            reason: String,
            candidateCount: Int
        ) {
            self.target = target
            self.pointPt = pointPt
            self.visible = visible
            self.enabled = enabled
            self.reachable = reachable
            self.actualWinner = actualWinner
            self.interceptedBy = interceptedBy
            self.reason = reason
            self.candidateCount = candidateCount
        }
    }

    /// Computes a clickable point in canvas points inside the exact convex polygon intersection of
    /// `region` (including `localClipRectPt`, `bodyScale`, and `bodyAngleRad`) with `viewportPt` and
    /// `region.clipRectPt`. Returns `nil` when the visible clipped intersection has negligible area.
    static func visibleClickPoint(for region: HitRegion, in viewportPt: CGSize) -> CGPoint? {
        guard region.bodyScale > 0.001 else { return nil }
        let effectiveLocalRect: CGRect
        if let lc = region.localClipRectPt {
            let inter = region.rectPt.intersection(lc)
            if inter.isNull || inter.width <= 1e-4 || inter.height <= 1e-4 { return nil }
            effectiveLocalRect = inter
        } else {
            guard region.rectPt.width > 1e-4, region.rectPt.height > 1e-4 else { return nil }
            effectiveLocalRect = region.rectPt
        }

        var clipBounds = CGRect(origin: .zero, size: viewportPt)
        if let clip = region.clipRectPt {
            clipBounds = clipBounds.intersection(clip)
        }
        guard !clipBounds.isNull, clipBounds.width > 0.5, clipBounds.height > 0.5 else { return nil }

        let mSin = sinf(region.bodyAngleRad) * region.bodyScale
        let mCos = cosf(region.bodyAngleRad) * region.bodyScale
        if abs(mSin) <= 1e-5 && abs(mCos - 1.0) <= 1e-5 {
            let visible = effectiveLocalRect.intersection(clipBounds)
            guard !visible.isNull, visible.width > 0.5, visible.height > 0.5 else { return nil }
            return CGPoint(x: visible.midX, y: visible.midY)
        }

        let c = CGFloat(mCos)
        let s = CGFloat(mSin)
        let pivot = region.bodyPivotPt
        @inline(__always)
        func toScreen(_ p: CGPoint) -> CGPoint {
            let dx = p.x - pivot.x
            let dy = p.y - pivot.y
            return CGPoint(x: pivot.x + dx * c - dy * s, y: pivot.y + dx * s + dy * c)
        }
        var poly: [CGPoint] = [
            toScreen(CGPoint(x: effectiveLocalRect.minX, y: effectiveLocalRect.minY)),
            toScreen(CGPoint(x: effectiveLocalRect.maxX, y: effectiveLocalRect.minY)),
            toScreen(CGPoint(x: effectiveLocalRect.maxX, y: effectiveLocalRect.maxY)),
            toScreen(CGPoint(x: effectiveLocalRect.minX, y: effectiveLocalRect.maxY))
        ]

        func clipAgainstEdge(
            _ input: [CGPoint],
            inside: (CGPoint) -> Bool,
            intersect: (CGPoint, CGPoint) -> CGPoint
        ) -> [CGPoint] {
            guard !input.isEmpty else { return [] }
            var output: [CGPoint] = []
            output.reserveCapacity(input.count + 2)
            var prev = input[input.count - 1]
            var prevIn = inside(prev)
            for curr in input {
                let currIn = inside(curr)
                if currIn {
                    if !prevIn { output.append(intersect(prev, curr)) }
                    output.append(curr)
                } else if prevIn {
                    output.append(intersect(prev, curr))
                }
                prev = curr
                prevIn = currIn
            }
            return output
        }

        let minX = clipBounds.minX, maxX = clipBounds.maxX
        let minY = clipBounds.minY, maxY = clipBounds.maxY
        poly = clipAgainstEdge(poly, inside: { $0.x >= minX }) { a, b in
            let t = (minX - a.x) / (b.x - a.x)
            return CGPoint(x: minX, y: a.y + (b.y - a.y) * t)
        }
        poly = clipAgainstEdge(poly, inside: { $0.x <= maxX }) { a, b in
            let t = (maxX - a.x) / (b.x - a.x)
            return CGPoint(x: maxX, y: a.y + (b.y - a.y) * t)
        }
        poly = clipAgainstEdge(poly, inside: { $0.y >= minY }) { a, b in
            let t = (minY - a.y) / (b.y - a.y)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: minY)
        }
        poly = clipAgainstEdge(poly, inside: { $0.y <= maxY }) { a, b in
            let t = (maxY - a.y) / (b.y - a.y)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: maxY)
        }

        guard poly.count >= 3 else { return nil }
        var twiceArea: CGFloat = 0
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for i in 0..<poly.count {
            let p0 = poly[i]
            let p1 = poly[(i + 1) % poly.count]
            twiceArea += (p0.x * p1.y - p1.x * p0.y)
            sumX += p0.x
            sumY += p0.y
        }
        guard abs(twiceArea) * 0.5 > 0.25 else { return nil }

        let center = region.screenCenterPt
        if clipBounds.contains(center) && region.containsScreenPoint(center) {
            return center
        }
        let interior = CGPoint(x: sumX / CGFloat(poly.count), y: sumY / CGFloat(poly.count))
        return (clipBounds.contains(interior) && region.containsScreenPoint(interior)) ? interior : nil
    }

    static func diagnoseClick(in regions: [HitRegion], at pointPt: CGPoint, intendedTargetID: String) -> GhostClickDiagnostic {
        switch resolveTarget(in: regions, id: intendedTargetID) {
        case .resolved(let r, let idx):
            return diagnoseClick(in: regions, at: pointPt, intendedTargetIndex: idx, intendedTargetLabel: r.id)
        case .ambiguous(let count, _):
            return GhostClickDiagnostic(
                target: intendedTargetID,
                pointPt: [(Double(pointPt.x) * 10).rounded() / 10, (Double(pointPt.y) * 10).rounded() / 10],
                visible: true,
                enabled: true,
                reachable: false,
                actualWinner: nil,
                interceptedBy: nil,
                reason: "ambiguousElement",
                candidateCount: count
            )
        case .notFound:
            return diagnoseClick(in: regions, at: pointPt, intendedTargetIndex: nil, intendedTargetLabel: intendedTargetID)
        }
    }

    /// Diagnoses a click against a specific resolved region index in `regions`, preserving exact identity
    /// even when multiple regions share fields.
    static func diagnoseClick(
        in regions: [HitRegion],
        at pointPt: CGPoint,
        intendedTargetIndex: Int
    ) -> GhostClickDiagnostic {
        guard regions.indices.contains(intendedTargetIndex) else {
            return diagnoseClick(in: regions, at: pointPt, intendedTargetIndex: nil, intendedTargetLabel: "outOfBounds")
        }
        return diagnoseClick(
            in: regions,
            at: pointPt,
            intendedTargetIndex: intendedTargetIndex,
            intendedTargetLabel: regions[intendedTargetIndex].id
        )
    }

    private static func diagnoseClick(
        in regions: [HitRegion],
        at pointPt: CGPoint,
        intendedTargetIndex: Int?,
        intendedTargetLabel: String
    ) -> GhostClickDiagnostic {
        let targetRegion = intendedTargetIndex.map { regions[$0] }
        let visible = targetRegion != nil
        let enabled = targetRegion?.isEnabled ?? false

        var candidates: [HitRegion] = []
        var winnerIndex: Int?
        for (idx, r) in regions.enumerated() {
            if let clip = r.clipRectPt, !clip.contains(pointPt) { continue }
            if r.containsScreenPoint(pointPt) {
                candidates.append(r)
                if r.isEnabled && r.isInteractive && (winnerIndex == nil || r.zOrder >= regions[winnerIndex!].zOrder) {
                    winnerIndex = idx
                }
            }
        }
        let winner = winnerIndex.map { regions[$0] }

        let reachable: Bool
        let interceptedBy: String?
        let reason: String
        if !visible {
            reachable = false
            interceptedBy = winner?.id
            reason = "targetNotInScene"
        } else if !enabled {
            reachable = false
            interceptedBy = winner?.id
            reason = "targetDisabled"
        } else if let tr = targetRegion, !tr.isInteractive {
            reachable = false
            interceptedBy = winner?.id
            reason = "targetNotInteractive"
        } else if let tr = targetRegion, !tr.containsScreenPoint(pointPt) {
            reachable = false
            interceptedBy = winner?.id
            reason = "pointOutsideTargetBounds"
        } else if let tr = targetRegion, let clip = tr.clipRectPt, !clip.contains(pointPt) {
            reachable = false
            interceptedBy = winner?.id
            reason = "clippedByAncestor"
        } else if winnerIndex == intendedTargetIndex {
            reachable = true
            interceptedBy = nil
            reason = "ok"
        } else {
            reachable = false
            interceptedBy = winner?.id
            reason = "higherZOrder"
        }

        return GhostClickDiagnostic(
            target: intendedTargetLabel,
            pointPt: [(Double(pointPt.x) * 10).rounded() / 10, (Double(pointPt.y) * 10).rounded() / 10],
            visible: visible,
            enabled: enabled,
            reachable: reachable,
            actualWinner: winner?.id,
            interceptedBy: interceptedBy,
            reason: reason,
            candidateCount: candidates.count
        )
    }

    func diagnoseClick(at pointPt: CGPoint, intendedTargetID: String) -> GhostClickDiagnostic {
        Self.diagnoseClick(in: hitRegions, at: pointPt, intendedTargetID: intendedTargetID)
    }

    /// Deterministic JSON snapshot of the entire rendered scene for headless coding-agent verification.
    func dumpSceneJSON(sensitivityRegistry: ZeroKitSensitivityRegistry? = nil) -> String {
        struct RectDTO: Encodable {
            let x: Double, y: Double, w: Double, h: Double
            init(_ r: CGRect) {
                x = (Double(r.origin.x) * 10).rounded() / 10
                y = (Double(r.origin.y) * 10).rounded() / 10
                w = (Double(r.size.width) * 10).rounded() / 10
                h = (Double(r.size.height) * 10).rounded() / 10
            }
        }
        struct HitDTO: Encodable {
            let id: String
            let role: String
            let label: String
            let value: String?
            let groupID: String?
            let selected: Bool
            let enabled: Bool
            let zOrder: Int
            let rect: RectDTO
        }
        struct SceneDTO: Encodable {
            let viewportPt: [Double]
            let scale: Float
            let isLightMode: Bool
            let needsBlurPyramid: Bool
            let glassBandCount: Int
            let totalUIInstances: Int
            let totalCards: Int
            let totalGlyphQuads: Int
            let hitRegionCount: Int
            let namedRects: [String: RectDTO]
            let accessibilityNodes: [HitDTO]
        }

        var registry = sensitivityRegistry ?? ZeroKitSensitivityRegistry()
        registry.record(scene: self)
        let named = Dictionary(uniqueKeysWithValues: namedRectsPt.map { ($0.key, RectDTO($0.value)) })
        let axNodes = hitRegions.map { region -> HitDTO in
            let isSens = registry.isRecordedRegionSensitive(region)
            let safeLabel = isSens ? "[REDACTED]" : region.label
            let safeValue: String? = if isSens {
                region.value.map { $0.isEmpty ? "" : String(repeating: "•", count: $0.count) }
            } else {
                region.value
            }
            return HitDTO(
                id: region.id,
                role: region.role.rawValue,
                label: safeLabel,
                value: safeValue,
                groupID: region.groupID,
                selected: region.isSelected,
                enabled: region.isEnabled,
                zOrder: region.zOrder,
                rect: RectDTO(region.rectPt)
            )
        }
        let dto = SceneDTO(
            viewportPt: [Double(viewportPt.width), Double(viewportPt.height)],
            scale: scale,
            isLightMode: isLightMode,
            needsBlurPyramid: needsBlurPyramid,
            glassBandCount: glassBandsPx.count,
            totalUIInstances: totalUIInstances,
            totalCards: totalQuads,
            totalGlyphQuads: totalGlyphQuads,
            hitRegionCount: hitRegions.count,
            namedRects: named,
            accessibilityNodes: axNodes
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(dto), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}
