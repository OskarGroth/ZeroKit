import CoreGraphics
import Foundation
import simd

/// Pure-`ZeroKitCore` live Metal DevTools HUD (`ZeroKitInspectorOverlay`).
///
/// Drop this into any ZeroKit macOS or iOS scene (after your app UI has been emitted) to visualize:
/// - Every `HitRegion` wireframe box colored by semantic `AXRole` with `zOrder` badges
/// - Live **Ghost-Click Occlusion Alerts** (highlights any region whose center is intercepted by a higher `zOrder` region)
/// - Floating Liquid Glass HUD card showing hovered hit ID, role, rect, z-order, theme preset, and GPU instance counts
/// - Optional one-click `ZeroKitTheme` preset cycle & wireframe toggle
///
/// Usage inside `buildScene(...)`:
/// ```swift
/// inspector.draw(into: ctx, viewportPt: viewportPt, hoveredID: hoveredID, pointerPt: pointerPt)
/// ```
public final class ZeroKitInspectorOverlay {
    public var isEnabled: Bool
    public var showWireframes: Bool
    public var showGhostClickAlerts: Bool
    public var onThemeCycle: ((ZeroKitTheme) -> Void)? = nil

    public private(set) var lastHitCount: Int = 0
    public private(set) var lastOccludedIDs: [String] = []
    public private(set) var lastInspectedRegion: HitRegion? = nil

    public init(
        isEnabled: Bool = false,
        showWireframes: Bool = true,
        showGhostClickAlerts: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.showWireframes = showWireframes
        self.showGhostClickAlerts = showGhostClickAlerts
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        // ⌥⌘I toggles the Metal DevTools Inspector HUD
        let mods = event.modifiers.intersection([.command, .option, .control, .shift])
        if mods == [.command, .option],
           event.charactersIgnoringModifiers.lowercased() == "i" {
            isEnabled.toggle()
            return true
        }
        return false
    }

    @discardableResult
    public func handleAction(id: String, currentTheme: ZeroKitTheme? = nil) -> Bool {
        switch id {
        case "zk_insp_backdrop":
            return true
        case "zk_insp_close":
            isEnabled = false
            return true
        case "zk_insp_wire":
            showWireframes.toggle()
            return true
        case "zk_insp_ghost":
            showGhostClickAlerts.toggle()
            return true
        case "zk_insp_theme":
            let presets = ZeroKitTheme.allPresets
            if let cur = currentTheme, let idx = presets.firstIndex(where: { $0.id == cur.id }) {
                let next = presets[(idx + 1) % presets.count]
                onThemeCycle?(next)
            } else if let first = presets.first {
                onThemeCycle?(first)
            }
            return true
        default:
            return false
        }
    }

    private func visibleRect(of r: HitRegion) -> CGRect {
        let base = r.clipRectPt.map { r.rectPt.intersection($0) } ?? r.rectPt
        return base.isNull ? .zero : base
    }

    private func roleColor(_ role: AXRole) -> SIMD4<Float> {
        switch role {
        case .button, .tab, .popUpButton:
            return SIMD4(0.24, 0.64, 1.00, 0.92)
        case .textField, .searchField, .textArea:
            return SIMD4(0.26, 0.88, 0.56, 0.92)
        case .slider, .toggle, .toggleChip:
            return SIMD4(0.98, 0.72, 0.22, 0.92)
        case .row, .cell, .card:
            return SIMD4(0.76, 0.52, 1.00, 0.85)
        default:
            return SIMD4(0.70, 0.76, 0.84, 0.75)
        }
    }

    /// Snapshots the app's emitted hit regions from `ctx` and draws DevTools overlays on `.overlay`.
    /// Call this at the END of `buildScene(...)` after emitting app geometry.
    public func draw(
        into ctx: RenderContext,
        viewportPt: CGSize,
        hoveredID: String? = nil,
        pointerPt: CGPoint? = nil
    ) {
        guard isEnabled else {
            lastHitCount = 0
            lastOccludedIDs.removeAll(keepingCapacity: true)
            lastInspectedRegion = nil
            return
        }

        // Snapshot app hit regions BEFORE registering inspector HUD buttons so HUD never flags app regions
        let appRegions = ctx.hitRegions
        lastHitCount = appRegions.count

        // Detect ghost clicks using RenderScene's exact hit-resolution rules (rotated screenCenterPt,
        // clipRectPt, isEnabled, and equal-zOrder last-registration-wins).
        var occluded: [String] = []
        if showGhostClickAlerts {
            let interactiveRegions = appRegions.filter { $0.isEnabled && $0.isInteractive }
            for r in interactiveRegions where r.role != .group {
                let eff = visibleRect(of: r)
                guard eff.width >= 2, eff.height >= 2 else { continue }
                let center = r.screenCenterPt
                let insideClip = r.clipRectPt.map { $0.contains(center) } ?? true
                guard insideClip else { continue }
                let diag = RenderScene.diagnoseClick(in: interactiveRegions, at: center, intendedTargetID: r.id)
                if !diag.reachable {
                    occluded.append(r.id)
                }
            }
        }
        lastOccludedIDs = occluded
        let occludedSet = Set(occluded)

        // Resolve inspected region under pointer using RenderScene's exact topmost hit logic
        var inspected: HitRegion? = nil
        if let pt = pointerPt {
            for r in appRegions where r.isEnabled {
                if let clip = r.clipRectPt, !clip.contains(pt) { continue }
                if r.containsScreenPoint(pt) {
                    if let prev = inspected {
                        if r.zOrder >= prev.zOrder { inspected = r }
                    } else {
                        inspected = r
                    }
                }
            }
        }
        if inspected == nil, let hid = hoveredID {
            inspected = appRegions.last(where: { $0.id == hid })
        }
        lastInspectedRegion = inspected

        // 1. Wireframe overlay for all app hit regions
        if showWireframes {
            for r in appRegions {
                let eff = visibleRect(of: r)
                guard eff.width >= 2, eff.height >= 2 else { continue }
                let isOccluded = occludedSet.contains(r.id)
                let isActive = (inspected?.id == r.id)
                let c = isOccluded ? SIMD4<Float>(1.0, 0.24, 0.30, 0.98) : roleColor(r.role)
                let fill = isOccluded
                    ? SIMD4<Float>(1.0, 0.24, 0.30, 0.22)
                    : (isActive ? SIMD4<Float>(c.x, c.y, c.z, 0.16) : SIMD4<Float>(c.x, c.y, c.z, 0.04))
                ctx.addRect(eff, radiusPt: 3, fill: fill, border: c, borderWidthPt: isActive || isOccluded ? 1.75 : 0.75, layer: .overlay)
            }
        } else if showGhostClickAlerts {
            for r in appRegions where occludedSet.contains(r.id) {
                let eff = visibleRect(of: r)
                guard eff.width >= 2, eff.height >= 2 else { continue }
                ctx.addRect(eff, radiusPt: 3, fill: SIMD4(1.0, 0.24, 0.30, 0.24), border: SIMD4(1.0, 0.24, 0.30, 0.98), borderWidthPt: 2.0, layer: .overlay)
            }
        }

        // 2. Floating Liquid Glass Metal DevTools HUD Card (bottom-right, strictly above all app hits)
        let hudBaseZ = max(950, (appRegions.map(\.zOrder).max() ?? 0) + 10)
        let hudBtnZ = hudBaseZ + 10
        let cardW = min(312, max(220, viewportPt.width - 24))
        let cardH: CGFloat = 152
        let card = CGRect(
            x: max(12, viewportPt.width - cardW - 14),
            y: max(12, viewportPt.height - cardH - 48),
            width: cardW,
            height: cardH
        )
        let pal = ctx.palette
        let r = ctx.themeRadius(14)
        ctx.addSoftShadow(card, radiusPt: r, sigmaPt: 16, offsetYPt: 6, color: SIMD4(0, 0, 0, pal.isLight ? 0.18 : 0.42), layer: .overlay)
        ctx.addLiquidGlass(card, radiusPt: r, border: pal.glassBorder, borderWidthPt: 0.75, strength: ctx.themeGlassStrength(1.0), layer: .overlay)
        // Full-card hit shield prevents clicks on HUD text/background from bleeding through to underlying app controls
        ctx.registerHit(HitRegion(id: "zk_insp_backdrop", rectPt: card, zOrder: hudBaseZ, role: .group, label: "ZeroKit Inspector Panel"))

        ctx.drawText("ZeroKit Inspector", xPt: Float(card.minX + 12), yPt: Float(card.minY + 10), role: .semibold, sizePt: 12.5, color: pal.textPrimary, clipPt: card, layer: .overlay)

        // Close button
        let closeBtn = CGRect(x: card.maxX - 30, y: card.minY + 7, width: 22, height: 22)
        ctx.addRect(closeBtn, radiusPt: 11, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: card, layer: .overlay)
        ctx.drawSymbol("xmark", centerXPt: Float(closeBtn.midX), centerYPt: Float(closeBtn.midY), pointSize: 9, role: .semibold, color: pal.textSecondary, layer: .overlay)
        ctx.registerHit(HitRegion(id: "zk_insp_close", rectPt: closeBtn, clipRectPt: card, zOrder: hudBtnZ, role: .button, label: "Close Inspector", cursor: .pointingHand))

        // Summary telemetry line
        let ghostColor = occluded.isEmpty ? pal.good : pal.danger
        let statusLine = "Hits: \(appRegions.count)  ·  Ghost Alerts: \(occluded.count)"
        ctx.drawText(statusLine, xPt: Float(card.minX + 12), yPt: Float(card.minY + 32), role: .mono, sizePt: 11, color: ghostColor, maxWidthPt: card.width - 24, clipPt: card, layer: .overlay)

        // Inspected element readout
        let targetLine: String
        let geomLine: String
        if let hit = inspected {
            targetLine = "Target: \(hit.id) (\(hit.role.rawValue), z=\(hit.zOrder))"
            let er = visibleRect(of: hit)
            geomLine = String(format: "Rect: (%.0f, %.0f) %.0f×%.0f · Theme: %@", er.minX, er.minY, er.width, er.height, ctx.theme.displayName)
        } else {
            targetLine = "Target: (hover any region)"
            geomLine = "Theme: \(ctx.theme.displayName) · Radius ×\(String(format: "%.2f", ctx.theme.radiusScale))"
        }
        ctx.drawText(targetLine, xPt: Float(card.minX + 12), yPt: Float(card.minY + 52), role: .mono, sizePt: 10.5, color: pal.textPrimary, maxWidthPt: card.width - 24, clipPt: card, layer: .overlay)
        ctx.drawText(geomLine, xPt: Float(card.minX + 12), yPt: Float(card.minY + 70), role: .mono, sizePt: 10.5, color: pal.textSecondary, maxWidthPt: card.width - 24, clipPt: card, layer: .overlay)

        // Bottom toggle pills: Wireframes, Ghost Check, Cycle Theme
        let btnY = card.maxY - 36
        let btnSpecs: [(id: String, label: String, active: Bool)] = [
            ("zk_insp_wire", "Boxes", showWireframes),
            ("zk_insp_ghost", "Ghosts", showGhostClickAlerts),
            ("zk_insp_theme", "Theme ↻", false)
        ]
        let gap: CGFloat = 6
        let btnW = (card.width - 24 - gap * 2) / 3.0
        for (i, spec) in btnSpecs.enumerated() {
            let br = CGRect(x: card.minX + 12 + CGFloat(i) * (btnW + gap), y: btnY, width: btnW, height: 26)
            let fill = spec.active ? pal.accent : pal.surfaceSubtle
            let ink = spec.active ? ZeroKitTheme.accessibleForeground(on: pal.accent) : pal.textPrimary
            ctx.addRect(br, radiusPt: ctx.themeRadius(7), fill: fill, border: spec.active ? .zero : pal.border, borderWidthPt: 0.5, clipPt: card, layer: .overlay)
            ctx.drawText(spec.label, xPt: Float(br.minX + 8), yPt: Float(br.minY + 6), role: .medium, sizePt: 11, color: ink, maxWidthPt: max(12, br.width - 12), clipPt: br, layer: .overlay)
            ctx.registerHit(HitRegion(id: spec.id, rectPt: br, clipRectPt: card, zOrder: hudBtnZ, role: .button, label: spec.label, isSelected: spec.active, cursor: .pointingHand))
        }
    }
}
