import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Blueprint 5: Native Inspector Form + Live GPU Vector Gauges (~135 LOC).
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app and customize freely.
/// Demonstrates:
/// - `FlexLayout` grouped macOS/iOS inspector sections with zero manual Y-stack drift
/// - Pure-Metal toggles + segmented picker respecting live system accent color (`ctx.palette.accent`)
/// - Mode 11 Analytical GPU `addArc` progress ring + `addSparkline` live telemetry curve
public final class NativeInspectorFormBlueprint {
    public var enableHardwareMotion: Bool = true
    public var enableEDRHeadroom: Bool = true
    public var qualityIndex: Int = 1 // 0 = Eco, 1 = Balanced, 2 = Ultra
    public var telemetrySamples: [Float] = [3.2, 2.9, 3.4, 2.7, 2.6, 3.1, 2.4, 2.5, 2.2, 2.8, 2.1, 2.3]
    public var gpuUtilization: Float = 0.68

    public init() {}

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        hoveredID: String?,
        focusedID: String?
    ) {
        let layout = FlexLayout.compute(
            LayoutBox(
                id: "root",
                axis: .vertical,
                gap: 14,
                padding: .all(16),
                children: [
                    LayoutBox(id: "header", height: 26),
                    LayoutBox(id: "telemetry_card", height: 112),
                    LayoutBox(id: "settings_card", height: 146)
                ]
            ),
            in: boundsPt
        )

        if let hdr = layout.rect("header") {
            ctx.drawText("Renderer Inspector", xPt: Float(hdr.minX), yPt: Float(hdr.minY + 2), role: .bold, sizePt: 17, color: ctx.palette.textPrimary)
        }

        // Card 1: Analytical GPU Vector Arc Gauge + Sparkline (Mode 11)
        if let card = layout.rect("telemetry_card") {
            ctx.addRect(card, radiusPt: 14, fill: ctx.palette.surfaceElevated, border: ctx.palette.border, borderWidthPt: 0.75)

            // Circular GPU budget arc gauge
            let ringCenter = CGPoint(x: card.minX + 54, y: card.midY)
            let ringR: Float = 32
            ctx.addArc(centerPt: ringCenter, radiusPt: ringR, startAngleRad: -.pi * 0.5, sweepAngleRad: .pi * 2, widthPt: 6, color: ctx.palette.surfaceSubtle)
            ctx.addArc(
                centerPt: ringCenter,
                radiusPt: ringR,
                startAngleRad: -.pi * 0.5,
                sweepAngleRad: .pi * 2 * max(0.02, min(1.0, gpuUtilization)),
                widthPt: 6,
                color: ctx.palette.accent,
                endColor: ctx.palette.good,
                glowRadiusPt: enableEDRHeadroom ? 4.0 : 0.0
            )
            let pctText = "\(Int((gpuUtilization * 100).rounded()))%"
            let pw = ctx.atlas.measureWidth(text: pctText, role: .semibold, sizePt: 14)
            ctx.drawText(pctText, xPt: Float(ringCenter.x - pw * 0.5), yPt: Float(ringCenter.y - 8), role: .semibold, sizePt: 14, color: ctx.palette.textPrimary)

            // Live frame-time sparkline
            let sparkRect = CGRect(x: card.minX + 108, y: card.minY + 34, width: max(40, card.width - 126), height: 58)
            ctx.drawText("Frame Budget (ms)", xPt: Float(sparkRect.minX), yPt: Float(card.minY + 12), role: .semibold, sizePt: 12, color: ctx.palette.textSecondary)
            ctx.addSparkline(
                values: telemetrySamples,
                in: sparkRect,
                minValue: 0,
                maxValue: 8.33,
                widthPt: 2.25,
                color: ctx.palette.accent,
                endColor: SIMD4(0.32, 0.85, 0.65, 1.0),
                glowRadiusPt: enableEDRHeadroom ? 5.0 : 0.0
            )
        }

        // Card 2: Grouped Inspector Controls
        if let card = layout.rect("settings_card") {
            ctx.addRect(card, radiusPt: 14, fill: ctx.palette.surfaceElevated, border: ctx.palette.border, borderWidthPt: 0.75)

            let rows = FlexLayout.compute(
                LayoutBox(
                    axis: .vertical,
                    gap: 8,
                    padding: .xy(14, 12),
                    children: [
                        LayoutBox(id: "row_motion", height: 32),
                        LayoutBox(id: "row_edr", height: 32),
                        LayoutBox(id: "row_quality", height: 34)
                    ]
                ),
                in: card
            )

            func drawToggleRow(id: String, title: String, isOn: Bool, rect: CGRect) {
                let hitID = "inspector.\(id)"
                ctx.drawText(title, xPt: Float(rect.minX), yPt: Float(rect.midY - 7.5), role: .medium, sizePt: 13, color: ctx.palette.textPrimary)
                let swR = CGRect(x: rect.maxX - 40, y: rect.midY - 11, width: 40, height: 22)
                let trackFill = isOn ? ctx.palette.accent : ctx.palette.surfaceSubtle
                ctx.addRect(swR, radiusPt: 11, fill: trackFill, border: focusedID == hitID ? ctx.palette.accent : ctx.palette.border, borderWidthPt: focusedID == hitID ? 2.0 : 0.5)
                let knobX = isOn ? (swR.maxX - 19) : (swR.minX + 3)
                ctx.addRect(CGRect(x: knobX, y: swR.minY + 3, width: 16, height: 16), radiusPt: 8, fill: SIMD4(1, 1, 1, 1))
                ctx.registerHit(HitRegion(id: hitID, rectPt: swR, zOrder: 60, role: .toggle, label: title, value: isOn ? "On" : "Off", isSelected: isOn, isFocused: focusedID == hitID, cursor: .pointingHand))
            }

            if let r = rows.rect("row_motion") {
                drawToggleRow(id: "motion", title: "120 Hz ProMotion Springs", isOn: enableHardwareMotion, rect: r)
            }
            if let r = rows.rect("row_edr") {
                drawToggleRow(id: "edr", title: "EDR Specular Glow", isOn: enableEDRHeadroom, rect: r)
            }
            if let r = rows.rect("row_quality") {
                ctx.drawText("Optical Quality", xPt: Float(r.minX), yPt: Float(r.midY - 7.5), role: .medium, sizePt: 13, color: ctx.palette.textPrimary)
                let segW: CGFloat = 186
                let segR = CGRect(x: r.maxX - segW, y: r.minY + 3, width: segW, height: 28)
                ctx.addRect(segR, radiusPt: 8, fill: ctx.palette.surfaceSubtle)
                let labels = ["Eco", "Balanced", "Ultra"]
                let cellW = segW / CGFloat(labels.count)
                for (i, title) in labels.enumerated() {
                    let cr = CGRect(x: segR.minX + CGFloat(i) * cellW + 2, y: segR.minY + 2, width: cellW - 4, height: segR.height - 4)
                    let hitID = "inspector.quality.\(i)"
                    let sel = (i == qualityIndex)
                    if sel {
                        ctx.addRect(cr, radiusPt: 6, fill: ctx.palette.surface, border: ctx.palette.border, borderWidthPt: 0.5)
                    } else if hoveredID == hitID {
                        ctx.addRect(cr, radiusPt: 6, fill: ctx.palette.surfaceSubtle)
                    }
                    let tw = ctx.atlas.measureWidth(text: title, role: sel ? .semibold : .medium, sizePt: 11.5)
                    ctx.drawText(title, xPt: Float(cr.midX - tw * 0.5), yPt: Float(cr.midY - 6.5), role: sel ? .semibold : .medium, sizePt: 11.5, color: sel ? ctx.palette.textPrimary : ctx.palette.textSecondary)
                    ctx.registerHit(HitRegion(id: hitID, rectPt: cr, zOrder: 60, role: .radioButton, label: title, isSelected: sel, isFocused: focusedID == hitID, cursor: .pointingHand))
                }
            }
        }
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        switch id {
        case "inspector.motion":
            enableHardwareMotion.toggle()
            return true
        case "inspector.edr":
            enableEDRHeadroom.toggle()
            return true
        case "inspector.quality.0":
            qualityIndex = 0
            return true
        case "inspector.quality.1":
            qualityIndex = 1
            return true
        case "inspector.quality.2":
            qualityIndex = 2
            return true
        default:
            return false
        }
    }
}
