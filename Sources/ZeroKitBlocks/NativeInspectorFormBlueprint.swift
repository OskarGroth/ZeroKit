import CoreGraphics
import Foundation
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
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
    public let controlState = ControlStateStore()

    private var switchRects: [String: CGRect] = [:]
    private var activeToggle: ToggleBehavior?

    public init() {}

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        controlState.step(dt: dt, reduceMotion: reduceMotion)
    }

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        hoveredID: String?,
        focusedID: String?
    ) {
        switchRects.removeAll(keepingCapacity: true)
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
            let pctY = ctx.centeredTextOriginY(text: pctText, centerYPt: ringCenter.y, role: .semibold, sizePt: 14, applyTextScale: false)
            ctx.drawText(pctText, xPt: Float(ringCenter.x - pw * 0.5), yPt: pctY, role: .semibold, sizePt: 14, color: ctx.palette.textPrimary)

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
                let rowTextY = ctx.centeredTextOriginY(text: title, centerYPt: rect.midY, role: .medium, sizePt: 13, applyTextScale: false)
                ctx.drawText(title, xPt: Float(rect.minX), yPt: rowTextY, role: .medium, sizePt: 13, color: ctx.palette.textPrimary, maxWidthPt: max(40, rect.width - 66))
                let swR = CGRect(x: rect.maxX - 54, y: rect.midY - 12, width: 54, height: 24)
                let pressed = activeToggle.flatMap { $0.id == hitID ? $0 : nil }
                switchRects[hitID] = MacOSControls.drawSwitch(
                    into: ctx,
                    id: hitID,
                    rectPt: swR,
                    isOn: isOn,
                    dragProgress: pressed?.dragProgress,
                    isPressed: pressed != nil,
                    isFocused: focusedID == hitID,
                    state: controlState,
                    layer: .baseChrome,
                    zOrder: 60
                )
            }

            if let r = rows.rect("row_motion") {
                drawToggleRow(id: "motion", title: "120 Hz ProMotion Springs", isOn: enableHardwareMotion, rect: r)
            }
            if let r = rows.rect("row_edr") {
                drawToggleRow(id: "edr", title: "EDR Specular Glow", isOn: enableEDRHeadroom, rect: r)
            }
            if let r = rows.rect("row_quality") {
                let segW: CGFloat = min(186, max(120, r.width * 0.54))
                let qTextY = ctx.centeredTextOriginY(text: "Optical Quality", centerYPt: r.midY, role: .medium, sizePt: 13, applyTextScale: false)
                ctx.drawText("Optical Quality", xPt: Float(r.minX), yPt: qTextY, role: .medium, sizePt: 13, color: ctx.palette.textPrimary, maxWidthPt: max(40, r.width - segW - 10))
                let segR = CGRect(x: r.maxX - segW, y: r.minY + 5, width: segW, height: 24)
                _ = MacOSControls.drawSegmentedControl(
                    into: ctx,
                    idPrefix: "inspector.quality",
                    rectPt: segR,
                    segments: ["Eco", "Balanced", "Ultra"],
                    selectedIndex: qualityIndex,
                    idSeparator: ".",
                    focusedID: focusedID,
                    layer: .baseChrome,
                    zOrder: 60
                )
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

    /// Optional: forward pointer events to drag the switches. Hosts that don't still toggle them via `handleAction(id:)`.
    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        for (id, rect) in switchRects {
            var toggle = ToggleBehavior(id: id, isOn: id == "inspector.motion" ? enableHardwareMotion : enableEDRHeadroom)
            if toggle.handlePointerDown(at: pointPt, hitRect: rect) {
                activeToggle = toggle
                return true
            }
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        activeToggle?.handlePointerDrag(to: pointPt, travelPt: MacOSControls.switchThumbTravelPt)
    }

    public func handlePointerUp(cancelled: Bool = false) {
        guard var toggle = activeToggle else { return }
        activeToggle = nil
        guard toggle.handlePointerUp(cancelled: cancelled).isCommitted else { return }
        if toggle.id == "inspector.motion" {
            enableHardwareMotion = toggle.isOn
        } else {
            enableEDRHeadroom = toggle.isOn
        }
    }
}
