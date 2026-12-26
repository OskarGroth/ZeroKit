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
/// Compatibility alias for `InspectorOverlay`.
public typealias ZeroKitInspectorOverlay = InspectorOverlay

public final class InspectorOverlay {
    public var isEnabled: Bool
    public var showWireframes: Bool
    public var showGhostClickAlerts: Bool
    public var showAXCallouts: Bool
    public var onThemeCycle: ((ZeroKitTheme) -> Void)? = nil

    public private(set) var lastHitCount: Int = 0
    public private(set) var lastOccludedIDs: [String] = []
    public private(set) var lastUnlabeledAXIDs: [String] = []
    public private(set) var lastInspectedRegion: HitRegion? = nil
    public private(set) var lastHudRectPt: CGRect = .zero

    public init(
        isEnabled: Bool = false,
        showWireframes: Bool = true,
        showGhostClickAlerts: Bool = true,
        showAXCallouts: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.showWireframes = showWireframes
        self.showGhostClickAlerts = showGhostClickAlerts
        self.showAXCallouts = showAXCallouts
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
        case "zk_insp_ax":
            showAXCallouts.toggle()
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
        let bounds = r.screenBoundingRectPt
        let base = r.clipRectPt.map { bounds.intersection($0) } ?? bounds
        return base.isNull ? .zero : base
    }

    /// Maps semantic `AXRole` to the exported macOS/VoiceOver accessibility role name.
    public static func axRoleName(for role: AXRole) -> String {
        switch role {
        case .button, .pageDot: return "AXButton"
        case .toggle, .toggleChip: return "AXCheckBox"
        case .tab, .radioButton: return "AXRadioButton"
        case .disclosure: return "AXDisclosureTriangle"
        case .slider: return "AXSlider"
        case .popUpButton: return "AXPopUpButton"
        case .menu: return "AXMenu"
        case .menuItem: return "AXMenuItem"
        case .progressIndicator: return "AXProgressIndicator"
        case .link: return "AXLink"
        case .image: return "AXImage"
        case .table: return "AXTable"
        case .cell: return "AXCell"
        case .textField: return "AXTextField"
        case .textArea: return "AXTextArea"
        case .searchField: return "AXSearchField"
        case .scrollArea: return "AXScrollArea"
        case .list: return "AXList"
        case .row: return "AXRow"
        case .heading: return "AXHeading"
        case .staticText: return "AXStaticText"
        case .carousel, .card, .group: return "AXGroup"
        }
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

    /// Snapshots the app's emitted hit regions from `ctx` and draws DevTools + Accessibility overlays on `.overlay`.
    /// Call this at the END of `buildScene(...)` after emitting app geometry.
    /// Pass `avoidBottomRightRectPt` when another bottom-right HUD (e.g. Performance telemetry) is open so the two panels never overlap.
    public func draw(
        into ctx: RenderContext,
        viewportPt: CGSize,
        hoveredID: String? = nil,
        pointerPt: CGPoint? = nil,
        avoidBottomRightRectPt: CGRect? = nil
    ) {
        guard isEnabled else {
            lastHitCount = 0
            lastOccludedIDs.removeAll(keepingCapacity: true)
            lastUnlabeledAXIDs.removeAll(keepingCapacity: true)
            lastInspectedRegion = nil
            lastHudRectPt = .zero
            return
        }

        // Snapshot app hit regions BEFORE registering inspector HUD buttons so HUD never flags app regions
        let appRegions = ctx.hitRegions
        lastHitCount = appRegions.count

        // Accessibility audit: find enabled interactive non-group controls missing an AX label
        var unlabeledAX: [String] = []
        var interactiveAXCount = 0
        for r in appRegions where r.isEnabled {
            if r.isInteractive && r.role != .group {
                interactiveAXCount += 1
                if r.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    unlabeledAX.append(r.id)
                }
            }
        }
        lastUnlabeledAXIDs = unlabeledAX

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

        // 2. Floating Liquid Glass Metal DevTools + Accessibility HUD Card (strictly above app hits, never overlapping avoidBottomRightRectPt)
        let hudBaseZ = max(950, (appRegions.map(\.zOrder).max() ?? 0) + 10)
        let hudBtnZ = hudBaseZ + 10
        let cardW = min(344, max(248, viewportPt.width - 24))
        let cardH: CGFloat = 190
        let defaultX = max(12, viewportPt.width - cardW - 14)
        let defaultY = max(12, viewportPt.height - cardH - 48)
        let card: CGRect
        if let avoid = avoidBottomRightRectPt, !avoid.isNull, !avoid.isEmpty {
            let leftX = avoid.minX - cardW - 12
            if leftX >= 12 {
                // Place cleanly side-by-side to the left of the Performance HUD, aligned at the same bottom edge
                card = CGRect(
                    x: leftX,
                    y: max(12, min(defaultY, avoid.maxY - cardH)),
                    width: cardW,
                    height: cardH
                )
            } else {
                // Narrow window fallback: stack cleanly above the Performance HUD
                card = CGRect(
                    x: defaultX,
                    y: max(12, avoid.minY - cardH - 10),
                    width: cardW,
                    height: cardH
                )
            }
        } else {
            card = CGRect(x: defaultX, y: defaultY, width: cardW, height: cardH)
        }
        lastHudRectPt = card
        let pal = ctx.palette
        let r = ctx.themeRadius(14)

        // 1b. Optional live on-canvas AX callout pill above the currently hovered/inspected control
        if showAXCallouts, let hit = inspected {
            let eff = visibleRect(of: hit)
            if eff.width >= 4, eff.height >= 4 {
                let axRoleStr = Self.axRoleName(for: hit.role)
                let lbl = hit.label.trimmingCharacters(in: .whitespacesAndNewlines)
                let valSuffix = (hit.value?.isEmpty == false) ? " · \(hit.value!)" : ""
                let tagText = lbl.isEmpty ? "\(axRoleStr) · unlabeled\(valSuffix)" : "\(axRoleStr) · \"\(lbl)\"\(valSuffix)"
                let tagW = min(max(90, ctx.atlas.measureWidth(text: tagText, role: .monoMedium, sizePt: 10) + 16), max(120, viewportPt.width - 24))
                let tagH: CGFloat = 20
                let tagX = max(8, min(viewportPt.width - tagW - 8, eff.minX))
                let preferAboveY = eff.minY - tagH - 5
                let tagY = preferAboveY >= 8 ? preferAboveY : min(viewportPt.height - tagH - 8, eff.maxY + 5)
                let tagRect = CGRect(x: tagX, y: tagY, width: tagW, height: tagH)
                if !tagRect.intersects(card) {
                    let tagBorder = lbl.isEmpty && hit.role != .group ? pal.warn : roleColor(hit.role)
                    let tagBg = pal.isLight ? SIMD4<Float>(0.97, 0.97, 0.985, 0.94) : SIMD4<Float>(0.10, 0.11, 0.13, 0.94)
                    ctx.addSoftShadow(tagRect, radiusPt: 6, sigmaPt: 6, offsetYPt: 2, color: SIMD4(0, 0, 0, pal.isLight ? 0.14 : 0.36), layer: .overlay)
                    ctx.addRect(tagRect, radiusPt: 6, fill: tagBg, border: tagBorder, borderWidthPt: 1.0, layer: .overlay)
                    ctx.drawText(tagText, xPt: Float(tagRect.minX + 8), yPt: Float(tagRect.minY + 4), role: .monoMedium, sizePt: 10, color: pal.textPrimary, maxWidthPt: tagRect.width - 16, clipPt: tagRect, layer: .overlay)
                }
            }
        }

        let hudTint = pal.isLight
            ? SIMD4<Float>(0.98, 0.98, 0.985, 0.88)
            : SIMD4<Float>(0.145, 0.145, 0.153, 0.88)
        ctx.addSoftShadow(card, radiusPt: r, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, pal.isLight ? 0.18 : 0.46), layer: .overlay)
        ctx.addLiquidGlass(card, radiusPt: r, tint: hudTint, border: pal.glassBorder, borderWidthPt: 1.0, strength: ctx.themeGlassStrength(1.0), layer: .overlay)
        // Full-card hit shield prevents clicks on HUD text/background from bleeding through to underlying app controls
        ctx.registerHit(HitRegion(id: "zk_insp_backdrop", rectPt: card, zOrder: hudBaseZ, role: .group, label: "ZeroKit Inspector Panel"))

        ctx.drawText("ZeroKit Inspector", xPt: Float(card.minX + 12), yPt: Float(card.minY + 10), role: .semibold, sizePt: 12.5, color: pal.textPrimary, clipPt: card, layer: .overlay)
        let shortcutText = "⌥⌘I"
        let scW = Float(ctx.atlas.measureWidth(text: shortcutText, role: .monoMedium, sizePt: 9.5))
        ctx.drawText(shortcutText, xPt: Float(card.maxX - 38) - scW, yPt: Float(card.minY + 12), role: .monoMedium, sizePt: 9.5, color: pal.textMuted, clipPt: card, layer: .overlay)

        // Close button
        let closeBtn = CGRect(x: card.maxX - 30, y: card.minY + 7, width: 22, height: 22)
        ctx.addRect(closeBtn, radiusPt: 11, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: card, layer: .overlay)
        ctx.drawSymbol("xmark", centerXPt: Float(closeBtn.midX), centerYPt: Float(closeBtn.midY), pointSize: 9, role: .semibold, color: pal.textSecondary, layer: .overlay)
        ctx.registerHit(HitRegion(id: "zk_insp_close", rectPt: closeBtn, clipRectPt: card, zOrder: hudBtnZ, role: .button, label: "Close Inspector", cursor: .pointingHand))

        // Summary telemetry + AX audit line
        let summaryColor: SIMD4<Float> = !occluded.isEmpty ? pal.danger : (!unlabeledAX.isEmpty ? pal.warn : pal.good)
        let statusLine = "Hits: \(appRegions.count) · Ghosts: \(occluded.count) · AX Gaps: \(unlabeledAX.count)"
        ctx.drawText(statusLine, xPt: Float(card.minX + 12), yPt: Float(card.minY + 32), role: .mono, sizePt: 10.5, color: summaryColor, maxWidthPt: card.width - 24, clipPt: card, layer: .overlay)

        // Inspected element + Accessibility readout
        let targetLine: String
        let axLine: String
        let axColor: SIMD4<Float>
        let stateLine: String
        let geomLine: String
        if let hit = inspected {
            let axRoleStr = Self.axRoleName(for: hit.role)
            targetLine = "Target: \(hit.id) (z=\(hit.zOrder))"
            let trimmedLabel = hit.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let labelDisplay = trimmedLabel.isEmpty ? "(unlabeled)" : "\"\(trimmedLabel)\""
            let valuePart = (hit.value?.isEmpty == false) ? " · val: \"\(hit.value!)\"" : ""
            axLine = "AX: \(axRoleStr) · \(labelDisplay)\(valuePart)"
            axColor = (trimmedLabel.isEmpty && hit.isInteractive && hit.role != .group) ? pal.warn : pal.accent

            var flags: [String] = [hit.isEnabled ? "enabled" : "disabled"]
            if hit.isSelected { flags.append("selected") }
            if hit.isFocused { flags.append("focused") }
            if hit.supportsContextMenu { flags.append("ctx-menu") }
            if let help = hit.help, !help.isEmpty { flags.append("help") }
            if let rd = hit.roleDescription, !rd.isEmpty { flags.append(rd) }
            stateLine = "AX State: \(flags.joined(separator: ", "))"

            let er = visibleRect(of: hit)
            geomLine = String(format: "Rect: (%.0f, %.0f) %.0f×%.0f · Theme: %@", er.minX, er.minY, er.width, er.height, ctx.theme.displayName)
        } else {
            let containerCount = ctx.axContainers.count
            targetLine = "Target: (hover any control to inspect AX)"
            axLine = "AX Tree: \(interactiveAXCount) interactive · \(containerCount) groups"
            axColor = pal.accent
            let rtStr = ctx.reduceTransparency ? "RT:on" : "RT:off"
            let hcStr = ctx.increaseContrast ? "HC:on" : "HC:off"
            let rmStr = ctx.reduceMotion ? "RM:on" : "RM:off"
            stateLine = String(format: "AX Prefs: Text %.2f× · %@ · %@ · %@", ctx.textScale, rtStr, hcStr, rmStr)
            geomLine = "Theme: \(ctx.theme.displayName) · Radius ×\(String(format: "%.2f", ctx.theme.radiusScale)) · \(ctx.isRTL ? "RTL" : "LTR")"
        }
        ctx.drawText(targetLine, xPt: Float(card.minX + 12), yPt: Float(card.minY + 52), role: .mono, sizePt: 10.5, color: pal.textPrimary, maxWidthPt: card.width - 24, clipPt: card, layer: .overlay)
        ctx.drawText(axLine, xPt: Float(card.minX + 12), yPt: Float(card.minY + 70), role: .monoMedium, sizePt: 10.5, color: axColor, maxWidthPt: card.width - 24, clipPt: card, layer: .overlay)
        ctx.drawText(stateLine, xPt: Float(card.minX + 12), yPt: Float(card.minY + 88), role: .mono, sizePt: 10, color: pal.textSecondary, maxWidthPt: card.width - 24, clipPt: card, layer: .overlay)
        ctx.drawText(geomLine, xPt: Float(card.minX + 12), yPt: Float(card.minY + 106), role: .mono, sizePt: 10, color: pal.textMuted, maxWidthPt: card.width - 24, clipPt: card, layer: .overlay)

        // Bottom toggle pills: Boxes, Ghosts, AX Tag, Theme ↻
        let btnY = card.maxY - 36
        let btnSpecs: [(id: String, label: String, active: Bool)] = [
            ("zk_insp_wire", "Boxes", showWireframes),
            ("zk_insp_ghost", "Ghosts", showGhostClickAlerts),
            ("zk_insp_ax", "AX Tag", showAXCallouts),
            ("zk_insp_theme", "Theme ↻", false)
        ]
        let gap: CGFloat = 5
        let btnW = (card.width - 24 - gap * CGFloat(btnSpecs.count - 1)) / CGFloat(btnSpecs.count)
        for (i, spec) in btnSpecs.enumerated() {
            let br = CGRect(x: card.minX + 12 + CGFloat(i) * (btnW + gap), y: btnY, width: btnW, height: 26)
            let fill = spec.active ? pal.accent : pal.surfaceSubtle
            let ink = spec.active ? ZeroKitTheme.accessibleForeground(on: pal.accent) : pal.textPrimary
            ctx.addRect(br, radiusPt: ctx.themeRadius(7), fill: fill, border: spec.active ? .zero : pal.border, borderWidthPt: 0.5, clipPt: card, layer: .overlay)
            let tw = ctx.atlas.measureWidth(text: spec.label, role: .medium, sizePt: 10.5)
            let tx = Float(br.minX + max(5, (br.width - tw) * 0.5))
            ctx.drawText(spec.label, xPt: tx, yPt: Float(br.minY + 6), role: .medium, sizePt: 10.5, color: ink, maxWidthPt: max(12, br.width - 8), clipPt: br, layer: .overlay)
            ctx.registerHit(HitRegion(id: spec.id, rectPt: br, clipRectPt: card, zOrder: hudBtnZ, role: .button, label: spec.label, isSelected: spec.active, cursor: .pointingHand))
        }
    }
}
