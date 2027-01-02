import CoreGraphics
import Foundation
import Metal
import XCTest
import ZeroKitBlocks
import ZeroKitCore
import ZeroKitAutomation
import ZeroKitMac
import ZeroKitShowcaseKit
import ZeroKitTestKit
import ZeroKitUI
import simd

@MainActor
private final class StampStudioTestController: ZeroKitPageController {
    let studio = StampStudioBlueprint()

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        studio.step(dt: dt)
    }

    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        studio.draw(
            into: ctx,
            boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 12, dy: 12),
            hoveredID: hoveredID,
            focusedID: focusedID,
            pointerPt: pointerPt
        )
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        _ = studio.handleAction(id: id)
    }

    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        studio.handlePointerDown(at: pointPt)
    }

    func handlePointerDrag(pointPt: CGPoint) {
        _ = studio.handlePointerDragged(to: pointPt)
    }

    func handlePointerUp(pointPt: CGPoint) {
        studio.handlePointerUp()
    }
}

final class StampStudioTests: XCTestCase {
    @MainActor
    func testStampStudioLayoutInvariantsAndInteractions() throws {
        let ctrl = StampStudioTestController()
        let desktopHarness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 1020, height: 680))
        _ = try desktopHarness.renderFrame()
        let desktopReport = try desktopHarness.auditInvariants()
        XCTAssertTrue(desktopReport.passed, "StampStudio desktop invariants failed: \(desktopReport.violations)")

        // Compact mobile viewport invariants
        let mobileHarness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 390, height: 660))
        _ = try mobileHarness.renderFrame()
        let mobileReport = try mobileHarness.auditInvariants()
        XCTAssertTrue(mobileReport.passed, "StampStudio mobile invariants failed: \(mobileReport.violations)")

        // Restore desktop stage rect and exercise interactive actions
        _ = try desktopHarness.renderFrame()
        let initialCount = ctrl.studio.placedStamps.count
        XCTAssertEqual(initialCount, 3)

        var pressedFinishes: [StampStudioBlueprint.StampFinish] = []
        ctrl.studio.onStampPressed = { pressedFinishes.append($0) }

        XCTAssertTrue(ctrl.studio.handleAction(id: "stamp_design_\(StampStudioBlueprint.StampDesign.aqua.rawValue)"))
        XCTAssertEqual(ctrl.studio.selectedDesign, .aqua)
        XCTAssertTrue(ctrl.studio.handleAction(id: "stamp_finish_\(StampStudioBlueprint.StampFinish.champagne.rawValue)"))
        XCTAssertEqual(ctrl.studio.selectedFinish, .champagne)

        let centerPt = CGPoint(x: ctrl.studio.stageRectPt.midX, y: ctrl.studio.stageRectPt.midY)
        XCTAssertTrue(ctrl.studio.handlePointerDown(at: centerPt))
        XCTAssertEqual(ctrl.studio.placedStamps.count, initialCount + 1)
        XCTAssertEqual(pressedFinishes.last, .champagne)
        XCTAssertTrue(ctrl.studio.placedStamps.last!.isHeld)

        // Hold duration → ease-out ink transfer saturation curve (quick tap vs deliberate ~1.15s hold)
        let quickTransfer = ctrl.studio.placedStamps.last!.inkTransfer
        var saturatedFired = false
        ctrl.studio.onStampSaturated = { saturatedFired = true }
        for _ in 0..<45 {
            _ = ctrl.studio.step(dt: 1.0 / 60.0)
        }
        XCTAssertFalse(saturatedFired, "Saturation should require the extended ~1.15s hold (not 0.75s)")
        for _ in 0..<30 {
            _ = ctrl.studio.step(dt: 1.0 / 60.0)
        }
        let heldTransfer = ctrl.studio.placedStamps.last!.inkTransfer
        XCTAssertGreaterThan(heldTransfer, quickTransfer + 0.40, "Holding a stamp should saturate ink transfer smoothly")
        XCTAssertTrue(saturatedFired, "Expected saturation callback after ~1.15s hold")

        ctrl.studio.handlePointerUp()
        XCTAssertFalse(ctrl.studio.placedStamps.last!.isHeld)

        // Surface cycling: Ticket -> Obsidian -> Photo -> Ticket
        XCTAssertEqual(ctrl.studio.paperStock, .ticketGuilloche)
        XCTAssertTrue(ctrl.studio.handleAction(id: "stamp_toggle_paper"))
        XCTAssertEqual(ctrl.studio.paperStock, .obsidianCard)
        XCTAssertTrue(ctrl.studio.handleAction(id: "stamp_toggle_paper"))
        XCTAssertEqual(ctrl.studio.paperStock, .photoMemory)
        XCTAssertTrue(ctrl.studio.handleAction(id: "stamp_toggle_paper"))
        XCTAssertEqual(ctrl.studio.paperStock, .ticketGuilloche)

        // Wet ink dries monotonically post-lift when stepped
        XCTAssertTrue(ctrl.studio.handleAction(id: "stamp_finish_\(StampStudioBlueprint.StampFinish.vermilion.rawValue)"))
        ctrl.studio.wetnessSlider.value = 0.80
        XCTAssertTrue(ctrl.studio.stampNormalized(at: SIMD2(0.45, 0.55), held: false))
        let wetBefore = ctrl.studio.placedStamps.last!.wetness
        for _ in 0..<45 {
            _ = ctrl.studio.step(dt: 1.0 / 60.0)
        }
        let wetAfter = ctrl.studio.placedStamps.last!.wetness
        XCTAssertLessThan(wetAfter, wetBefore - 0.35, "Wet ink should visibly dry during post-lift settle")

        // Re-wet restores high wetness on ink stamps
        XCTAssertTrue(ctrl.studio.handleAction(id: "stamp_rewet"))
        XCTAssertGreaterThan(ctrl.studio.placedStamps.last!.wetness, 0.80)

        // Undo & Clear
        let countBeforeUndo = ctrl.studio.placedStamps.count
        XCTAssertTrue(ctrl.studio.handleAction(id: "stamp_undo"))
        XCTAssertEqual(ctrl.studio.placedStamps.count, countBeforeUndo - 1)
        XCTAssertTrue(ctrl.studio.handleAction(id: "stamp_clear"))
        XCTAssertTrue(ctrl.studio.placedStamps.isEmpty)
    }

    func testStampShaderWetInkAndGyroFoilGPUOracle() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw XCTSkip("No Metal GPU available")
        }

        let studio = StampStudioBlueprint()
        studio.clearPage()
        studio.paperStock = .ticketGuilloche
        studio.selectedDesign = .hello84
        studio.selectedFinish = .vermilion
        studio.wetnessSlider.value = 1.0
        studio.pressureSlider.value = 1.0
        studio.setExternalTilt(x: 0.35, y: -0.25)
        XCTAssertTrue(studio.stampNormalized(at: SIMD2(0.5, 0.5), held: false))
        for _ in 0..<25 { _ = studio.step(dt: 1.0 / 60.0) }
        studio.rewetAllStamps()

        let w = 256
        let h = 256
        let wetPixels = try studio.renderOffscreenFloat32(device: device, commandQueue: queue, width: w, height: h)
        XCTAssertEqual(wetPixels.count, w * h)

        // Verify all pixels are finite
        for p in wetPixels {
            XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.z.isFinite && p.w.isFinite)
        }

        // Paper margin (washi cream) is bright warm ivory
        let cornerPx = wetPixels[24 * w + 24]
        let cornerLuma = 0.2126 * cornerPx.x + 0.7152 * cornerPx.y + 0.0722 * cornerPx.z
        XCTAssertGreaterThan(cornerLuma, 0.78, "Washi Cream paper should be warm bright ivory, got luma=\(cornerLuma)")

        // Vermilion ink pixels exist inside stamp footprint with strong red dominance over green/blue
        var redInkPixels = 0
        for y in 64..<(h - 64) {
            for x in 64..<(w - 64) {
                let p = wetPixels[y * w + x]
                if p.x - p.y > 0.20 && p.x - p.z > 0.20 {
                    redInkPixels += 1
                }
            }
        }
        XCTAssertGreaterThan(redInkPixels, 600, "Expected crisp vermilion wet ink pixels across Hello '84 stamp, got \(redInkPixels)")

        // Compare wet (1.0) vs completely dried (0.0) ink under angled tilt
        studio.wetnessSlider.value = 0.0
        for _ in 0..<300 { _ = studio.step(dt: 1.0 / 30.0) }
        let dryPixels = try studio.renderOffscreenFloat32(device: device, commandQueue: queue, width: w, height: h)
        var maxWetDryDelta: Float = 0
        for i in 0..<wetPixels.count {
            let d = length(SIMD3(wetPixels[i].x, wetPixels[i].y, wetPixels[i].z) - SIMD3(dryPixels[i].x, dryPixels[i].y, dryPixels[i].z))
            if d > maxWetDryDelta { maxWetDryDelta = d }
        }
        XCTAssertGreaterThan(maxWetDryDelta, 0.06, "Wet ink should visually transition when drying to matte, maxDelta=\(maxWetDryDelta)")

        // Verify Obsidian cardstock + Gyro-reactive Champagne & Holo Prism Foil shimmer!
        for foilFinish in [StampStudioBlueprint.StampFinish.champagne, .holoPrism] {
            studio.clearPage()
            studio.paperStock = .obsidianCard
            studio.selectedDesign = .metalForge
            studio.selectedFinish = foilFinish
            studio.shimmerSlider.value = 1.25
            XCTAssertTrue(studio.stampNormalized(at: SIMD2(0.5, 0.5)))
            for _ in 0..<45 { _ = studio.step(dt: 1.0 / 60.0) }

            studio.setExternalTilt(x: -0.85, y: -0.55)
            for _ in 0..<40 { _ = studio.step(dt: 1.0 / 60.0) }
            let tiltA = try studio.renderOffscreenFloat32(device: device, commandQueue: queue, width: w, height: h)

            let obsCorner = tiltA[24 * w + 24]
            let obsLuma = 0.2126 * obsCorner.x + 0.7152 * obsCorner.y + 0.0722 * obsCorner.z
            XCTAssertLessThan(obsLuma, 0.20, "Obsidian cardstock should be dark, got luma=\(obsLuma)")

            studio.setExternalTilt(x: 0.85, y: 0.55)
            for _ in 0..<40 { _ = studio.step(dt: 1.0 / 60.0) }
            let tiltB = try studio.renderOffscreenFloat32(device: device, commandQueue: queue, width: w, height: h)

            var shimmerCount = 0
            var maxFoilDelta: Float = 0
            for y in 64..<(h - 64) {
                for x in 64..<(w - 64) {
                    let a = tiltA[y * w + x]
                    let b = tiltB[y * w + x]
                    let d = length(SIMD3(a.x, a.y, a.z) - SIMD3(b.x, b.y, b.z))
                    if d > maxFoilDelta { maxFoilDelta = d }
                    if d > 0.08 { shimmerCount += 1 }
                }
            }
            XCTAssertGreaterThan(maxFoilDelta, 0.15, "\(foilFinish.title) foil must shift noticeably with gyro tilt (maxDelta=\(maxFoilDelta))")
            XCTAssertGreaterThan(shimmerCount, 400, "\(foilFinish.title) foil should have widespread gyro-reactive shimmer pixels (got \(shimmerCount))")
        }

        // Verify Photo Memory mode switches to crisp white die-cut sticker border around the stamp!
        studio.clearPage()
        studio.paperStock = .photoMemory
        studio.selectedDesign = .hello84
        studio.selectedFinish = .indigo
        XCTAssertTrue(studio.stampNormalized(at: SIMD2(0.5, 0.5), held: false))
        for _ in 0..<30 { _ = studio.step(dt: 1.0 / 60.0) }
        let photoPixels = try studio.renderOffscreenFloat32(device: device, commandQueue: queue, width: w, height: h)
        let photoBg = photoPixels[20 * w + 20]
        let photoBgLuma = 0.2126 * photoBg.x + 0.7152 * photoBg.y + 0.0722 * photoBg.z
        XCTAssertLessThan(photoBgLuma, 0.45, "Photo twilight background should stay darker than white die-cut sticker")
        var brightStickerPixels = 0
        for y in 72..<(h - 72) {
            for x in 72..<(w - 72) {
                let p = photoPixels[y * w + x]
                let l = 0.2126 * p.x + 0.7152 * p.y + 0.0722 * p.z
                if l > 0.85 { brightStickerPixels += 1 }
            }
        }
        XCTAssertGreaterThan(brightStickerPixels, 1200, "Photo mode should render crisp white die-cut sticker backing behind stamp (got \(brightStickerPixels))")

        // Verify dry-tap vs full-hold physics AND per-stamp spatial variation on light taps!
        func countInkedPixels(_ pixels: [SIMD4<Float>]) -> (count: Int, avgInkStrength: Float) {
            var count = 0
            var strengthSum: Float = 0
            for y in 56..<(h - 56) {
                for x in 56..<(w - 56) {
                    let p = pixels[y * w + x]
                    let redDom = p.x - max(p.y, p.z)
                    if redDom > 0.14 {
                        count += 1
                        strengthSum += redDom
                    }
                }
            }
            return (count, count > 0 ? strengthSum / Float(count) : 0)
        }

        // 1. Light quick tap #1 (~40ms hold)
        studio.clearPage()
        studio.paperStock = .ticketGuilloche
        studio.selectedDesign = .hello84
        studio.selectedFinish = .vermilion
        studio.wetnessSlider.value = 0.90
        studio.pressureSlider.value = 0.95
        XCTAssertTrue(studio.stampNormalized(at: SIMD2(0.5, 0.5), held: true))
        for _ in 0..<2 { _ = studio.step(dt: 1.0 / 60.0) } // ~33ms light tap
        studio.releaseHeldStamp()
        for _ in 0..<20 { _ = studio.step(dt: 1.0 / 60.0) } // finish impact settle
        let lightTapA = try studio.renderOffscreenFloat32(device: device, commandQueue: queue, width: w, height: h)
        let statsLightA = countInkedPixels(lightTapA)

        // 2. Light quick tap #2 (same spot, same duration -> must transfer ink in DIFFERENT spots!)
        studio.clearPage()
        XCTAssertTrue(studio.stampNormalized(at: SIMD2(0.5, 0.5), held: true))
        for _ in 0..<2 { _ = studio.step(dt: 1.0 / 60.0) }
        studio.releaseHeldStamp()
        for _ in 0..<20 { _ = studio.step(dt: 1.0 / 60.0) }
        let lightTapB = try studio.renderOffscreenFloat32(device: device, commandQueue: queue, width: w, height: h)
        let statsLightB = countInkedPixels(lightTapB)

        // Measure pixel spatial difference between two light taps of identical duration
        var spatialDiffPixels = 0
        for y in 56..<(h - 56) {
            for x in 56..<(w - 56) {
                let idx = y * w + x
                let d = length(SIMD3(lightTapA[idx].x, lightTapA[idx].y, lightTapA[idx].z) - SIMD3(lightTapB[idx].x, lightTapB[idx].y, lightTapB[idx].z))
                if d > 0.10 { spatialDiffPixels += 1 }
            }
        }
        XCTAssertGreaterThan(spatialDiffPixels, 180, "Two light taps must transfer ink in noticeably different spots (got \(spatialDiffPixels) differing pixels)")

        // 3. Full firm hold (~1.25s sweet-spot hold -> much denser, darker, more uniform transfer than light taps!)
        studio.clearPage()
        XCTAssertTrue(studio.stampNormalized(at: SIMD2(0.5, 0.5), held: true))
        for _ in 0..<75 { _ = studio.step(dt: 1.0 / 60.0) }
        studio.releaseHeldStamp()
        for _ in 0..<10 { _ = studio.step(dt: 1.0 / 60.0) }
        let fullHold = try studio.renderOffscreenFloat32(device: device, commandQueue: queue, width: w, height: h)
        let statsFull = countInkedPixels(fullHold)

        let avgLightCount = (statsLightA.count + statsLightB.count) / 2
        XCTAssertGreaterThan(statsFull.count, Int(Double(avgLightCount) * 1.45), "Full hold (\(statsFull.count) px) should cover substantially more area than dry light taps (avg \(avgLightCount) px)")
        XCTAssertGreaterThan(statsFull.avgInkStrength, max(statsLightA.avgInkStrength, statsLightB.avgInkStrength) + 0.08, "Full hold ink should be noticeably richer/darker than light dry taps")

        // 4. Over-hold (~2.4s hold -> ink visibly over-bleeds / spreads wider beyond clean sweet-spot edges!)
        studio.clearPage()
        XCTAssertTrue(studio.stampNormalized(at: SIMD2(0.5, 0.5), held: true))
        for _ in 0..<145 { _ = studio.step(dt: 1.0 / 60.0) }
        studio.releaseHeldStamp()
        for _ in 0..<10 { _ = studio.step(dt: 1.0 / 60.0) }
        let overHold = try studio.renderOffscreenFloat32(device: device, commandQueue: queue, width: w, height: h)
        let statsOver = countInkedPixels(overHold)
        XCTAssertGreaterThan(statsOver.count, Int(Double(statsFull.count) * 1.08), "Over-hold (\(statsOver.count) px) should bleed/spread noticeably wider than sweet-spot hold (\(statsFull.count) px)")
    }
}
