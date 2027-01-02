import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import simd

// MARK: - Canonical RenderScene Structural & Design Polarity Auditor

public extension RenderScene {
    struct DesignViolation: Sendable, Equatable {
        public enum Severity: String, Sendable {
            case error
            case warning
        }

        public let rule: String
        public let severity: Severity
        public let message: String
        public let rectPt: CGRect
        public let nearestHitID: String?
        public let fixHint: String

        public init(
            rule: String,
            severity: Severity,
            message: String,
            rectPt: CGRect,
            nearestHitID: String?,
            fixHint: String
        ) {
            self.rule = rule
            self.severity = severity
            self.message = message
            self.rectPt = rectPt
            self.nearestHitID = nearestHitID
            self.fixHint = fixHint
        }
    }

    struct SceneInvariantReport: Sendable {
        public let violations: [String]
        public let designViolations: [DesignViolation]
        public let ghostClickDiagnostics: [GhostClickDiagnostic]
        public let hitRegionCount: Int
        public let interactiveRegionCount: Int

        public var allPassed: Bool {
            violations.isEmpty && !designViolations.contains(where: { $0.severity == .error })
        }

        public init(
            violations: [String],
            designViolations: [DesignViolation],
            ghostClickDiagnostics: [GhostClickDiagnostic],
            hitRegionCount: Int,
            interactiveRegionCount: Int
        ) {
            self.violations = violations
            self.designViolations = designViolations
            self.ghostClickDiagnostics = ghostClickDiagnostics
            self.hitRegionCount = hitRegionCount
            self.interactiveRegionCount = interactiveRegionCount
        }
    }

    /// Runs ZeroKit's canonical cross-platform scene audit shared by `TestHarness.auditInvariants()` and
    /// `ZeroKitAgentInspect`:
    /// 1. Finite HitRegion & clip geometry, valid slider numeric ranges, non-empty AX labels
    /// 2. Zero ghost-click occlusions on active interactive controls (respecting `activeModalMinZOrder`)
    /// 3. Zero-overhead GPU polarity & vibrancy audit directly over emitted `RenderScene` primitives:
    ///    - Rejects `.plusDarker` vibrant ink over dark glass/material surfaces
    ///    - Rejects `.plusLighter` vibrant ink over light glass/material surfaces
    ///    - Rejects vibrant ink drawn directly over opaque solid fills
    func auditInvariants(
        activeModalMinZOrder: Int? = nil,
        checkAccessibilityLabels: Bool = true,
        checkDesignPolarity: Bool = true,
        ignoredOcclusionIDs: Set<String> = []
    ) -> SceneInvariantReport {
        var violations: [String] = []
        var ghostDiags: [GhostClickDiagnostic] = []
        var interactiveCount = 0

        for (idx, r) in hitRegions.enumerated() {
            guard r.isEnabled && r.isInteractive else { continue }
            if let minZ = activeModalMinZOrder, r.zOrder < minZ { continue }
            interactiveCount += 1

            if !r.rectPt.origin.x.isFinite || !r.rectPt.origin.y.isFinite ||
                !r.rectPt.width.isFinite || !r.rectPt.height.isFinite ||
                r.rectPt.width <= 0 || r.rectPt.height <= 0 {
                violations.append("Invalid HitRegion geometry for '\(r.id)': \(r.rectPt)")
                continue
            }
            if let clip = r.clipRectPt, !clip.isNull,
               (!clip.origin.x.isFinite || !clip.origin.y.isFinite || !clip.width.isFinite || !clip.height.isFinite) {
                violations.append("Invalid HitRegion clipRectPt for '\(r.id)': \(clip)")
                continue
            }
            if let range = r.numericRange {
                if !range.lowerBound.isFinite || !range.upperBound.isFinite || range.lowerBound >= range.upperBound {
                    violations.append("Invalid numericRange for '\(r.id)': \(range)")
                } else if let val = r.numericValue, !val.isFinite {
                    violations.append("Non-finite numericValue for '\(r.id)': \(val)")
                }
            }
            if checkAccessibilityLabels && r.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                violations.append("Interactive HitRegion '\(r.id)' has empty accessibility label")
            }
            if !ignoredOcclusionIDs.contains(r.id),
               let pt = RenderScene.visibleClickPoint(for: r, in: viewportPt) {
                let diag = RenderScene.diagnoseClick(in: hitRegions, at: pt, intendedTargetIndex: idx)
                if !diag.reachable {
                    ghostDiags.append(diag)
                    violations.append("Ghost-click occlusion on '\(r.id)': intercepted by '\(diag.interceptedBy ?? diag.actualWinner ?? "unknown")' (\(diag.reason))")
                }
            }
        }

        let designViolations = checkDesignPolarity ? auditDesignPolarity() : []
        for dv in designViolations where dv.severity == .error {
            violations.append("[\(dv.rule)] \(dv.message) (fix: \(dv.fixHint))")
        }

        return SceneInvariantReport(
            violations: violations,
            designViolations: designViolations,
            ghostClickDiagnostics: ghostDiags,
            hitRegionCount: hitRegions.count,
            interactiveRegionCount: interactiveCount
        )
    }

    /// Zero-overhead design polarity & vibrancy audit over the retained `RenderScene` GPU primitives.
    /// Skips scenes with an active `RenderStyleTransform` (e.g. historical era morphs) and regions
    /// overlapping behind-window cutouts (where desktop luminance drives `adaptiveGlassIsLight`).
    func auditDesignPolarity() -> [DesignViolation] {
        guard hasRetainedGeometry, !auditSkipContrastCheck else { return [] }
        let s = max(1.0, scale)
        var out: [DesignViolation] = []
        var seenKeys: Set<String> = []

        @inline(__always)
        func rectContains(_ r: SIMD4<Float>, px: Float, py: Float) -> Bool {
            px >= r.x && px <= (r.x + r.z) && py >= r.y && py <= (r.y + r.w)
        }

        @inline(__always)
        func clipContains(_ clip: SIMD4<Float>, px: Float, py: Float) -> Bool {
            guard clip.z > 0 else { return true }
            if clip.x < -500_000 { return false }
            let h = abs(clip.w)
            guard h > 0 else { return false }
            return px >= clip.x && px <= (clip.x + clip.z) && py >= clip.y && py <= (clip.y + h)
        }

        func isOverCutout(px: Float, py: Float) -> Bool {
            for c in cutouts where c.opacity > 0.05 {
                if rectContains(c.rectPx, px: px, py: py) { return true }
            }
            return false
        }

        func nearestHitID(at pt: CGPoint) -> String? {
            for r in hitRegions.reversed() where r.rectPt.contains(pt) {
                return r.id
            }
            return nil
        }

        enum BackingSurface {
            case glass(isLight: Bool, rectPx: SIMD4<Float>)
            case opaqueSolid(rectPx: SIMD4<Float>)
        }

        func topmostBacking(upToLayer layerIdx: Int, maxUIInTopLayer: Int, px: Float, py: Float) -> BackingSurface? {
            for l in stride(from: layerIdx, through: 0, by: -1) {
                let ui = layerUI[l]
                let endIdx = (l == layerIdx) ? min(maxUIInTopLayer, ui.count) : ui.count
                guard endIdx > 0 else { continue }
                for i in stride(from: endIdx - 1, through: 0, by: -1) {
                    let inst = ui[i]
                    guard inst.params0.w > 0.05 else { continue }
                    guard rectContains(inst.rect, px: px, py: py), clipContains(inst.clipRect, px: px, py: py) else { continue }
                    let mode = Int(roundf(inst.params0.z))
                    switch mode {
                    case 1, 7, 8:
                        // Liquid Glass (1), Clear Glass Lens (7), Apple Window Material (8)
                        return .glass(isLight: inst.params1.x > 0.5, rectPx: inst.rect)
                    case 12:
                        // Programmable SurfaceMaterial (12): polarity in params4.w
                        return .glass(isLight: inst.params4.w > 0.5, rectPx: inst.rect)
                    case 0:
                        // Solid rounded rect: only counts as an opaque backing if fill itself is opaque
                        // (ignores hairline focus rings / borders with fill.w == 0 and subtle translucent hover washes).
                        if inst.fillColor.w >= 0.92 && inst.params0.w >= 0.92 {
                            return .opaqueSolid(rectPx: inst.rect)
                        }
                    default:
                        continue
                    }
                }
            }
            return nil
        }

        func inspectVibrantGlyph(_ g: GlyphInstanceGPU, vibrancy: GlyphVibrancy, layerIdx: Int, maxUIInTopLayer: Int) {
            guard g.rect.z > 0.5, g.rect.w > 0.5, g.color.w > 0.05, g.flags.x < 0.5 else { return }
            let cx = g.rect.x + g.rect.z * 0.5
            let cy = g.rect.y + g.rect.w * 0.5
            guard clipContains(g.clipRect, px: cx, py: cy) else { return }
            if isOverCutout(px: cx, py: cy) { return }

            guard let backing = topmostBacking(upToLayer: layerIdx, maxUIInTopLayer: maxUIInTopLayer, px: cx, py: cy) else {
                return
            }
            let pt = CGPoint(x: CGFloat(cx / s), y: CGFloat(cy / s))
            let hitID = nearestHitID(at: pt)
            let gRectPt = CGRect(x: CGFloat(g.rect.x / s), y: CGFloat(g.rect.y / s), width: CGFloat(g.rect.z / s), height: CGFloat(g.rect.w / s))

            switch backing {
            case .glass(let surfaceIsLight, let bRect):
                let isMismatch = (vibrancy == .plusDarker && !surfaceIsLight) || (vibrancy == .plusLighter && surfaceIsLight)
                guard isMismatch else { return }
                let bucket = hitID ?? "\(Int(bRect.x))_\(Int(bRect.y))_\(Int(bRect.z))_\(Int(bRect.w))"
                let key = "glass-polarity-mismatch:\(bucket)"
                guard seenKeys.insert(key).inserted else { return }
                let vibName = vibrancy == .plusDarker ? ".plusDarker (Light)" : ".plusLighter (Dark)"
                let surfName = surfaceIsLight ? "Light" : "Dark"
                let loc = hitID.map { " near '\($0)'" } ?? ""
                out.append(DesignViolation(
                    rule: "glass-polarity-mismatch",
                    severity: .error,
                    message: "\(vibName) vibrant ink drawn over \(surfName) glass/material\(loc)",
                    rectPt: gRectPt,
                    nearestHitID: hitID,
                    fixHint: "Use ctx.ink(.primary, on: .glass) or ctx.glassInk() so ink matches resolved palette.isLight."
                ))
            case .opaqueSolid(let bRect):
                let bucket = hitID ?? "\(Int(bRect.x))_\(Int(bRect.y))_\(Int(bRect.z))_\(Int(bRect.w))"
                let key = "vibrant-ink-on-opaque:\(bucket)"
                guard seenKeys.insert(key).inserted else { return }
                let vibName = vibrancy == .plusDarker ? ".plusDarker" : ".plusLighter"
                let loc = hitID.map { " near '\($0)'" } ?? ""
                out.append(DesignViolation(
                    rule: "vibrant-ink-on-opaque",
                    severity: .error,
                    message: "\(vibName) vibrant ink drawn over an opaque solid fill\(loc)",
                    rectPt: gRectPt,
                    nearestHitID: hitID,
                    fixHint: "Use ctx.ink(.primary, on: .palette) or ctx.ink(.primary, on: .filled(bg)) over opaque fills."
                ))
            }
        }

        let layerCount = layerUI.count
        for l in 0..<layerCount {
            let groups = layerOrderedGroups[l]
            if groups.isEmpty {
                let uiCount = layerUI[l].count
                for page in layerVibrantLighterGlyphs[l] {
                    for g in page { inspectVibrantGlyph(g, vibrancy: .plusLighter, layerIdx: l, maxUIInTopLayer: uiCount) }
                }
                for page in layerVibrantDarkerGlyphs[l] {
                    for g in page { inspectVibrantGlyph(g, vibrancy: .plusDarker, layerIdx: l, maxUIInTopLayer: uiCount) }
                }
            } else {
                for slice in groups {
                    let uiEnd = slice.uiRange.upperBound
                    for (pageIdx, range) in slice.vibrantLighterRanges.enumerated() where pageIdx < layerVibrantLighterGlyphs[l].count {
                        let page = layerVibrantLighterGlyphs[l][pageIdx]
                        for i in range where i < page.count {
                            inspectVibrantGlyph(page[i], vibrancy: .plusLighter, layerIdx: l, maxUIInTopLayer: uiEnd)
                        }
                    }
                    for (pageIdx, range) in slice.vibrantDarkerRanges.enumerated() where pageIdx < layerVibrantDarkerGlyphs[l].count {
                        let page = layerVibrantDarkerGlyphs[l][pageIdx]
                        for i in range where i < page.count {
                            inspectVibrantGlyph(page[i], vibrancy: .plusDarker, layerIdx: l, maxUIInTopLayer: uiEnd)
                        }
                    }
                }
            }
        }

        return out
    }
}
