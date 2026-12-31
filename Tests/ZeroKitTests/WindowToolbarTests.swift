import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers
import XCTest
@testable @_spi(ZeroKitGPU) import ZeroKitCore
@testable import ZeroKitMac
@testable import ZeroKitUI
@testable import ZeroKitShowcaseKit
import ZeroKitTestKit

final class WindowToolbarTests: XCTestCase {
    private func makeSampleToolbar() -> WindowToolbar {
        WindowToolbar(
            leadingGroups: [
                .single(.init(id: "tb_sidebar", symbol: "sidebar.left", label: "Toggle Sidebar", isToggle: true))
            ],
            center: .tabs([
                .init(id: "displays", title: "Displays"),
                .init(id: "playback", title: "Playback"),
                .init(id: "sound", title: "Sound"),
                .init(id: "content", title: "Content")
            ]),
            trailingGroups: [
                .init(id: "tb_actions", items: [
                    .init(id: "tb_share", symbol: "square.and.arrow.up", label: "Share"),
                    .init(id: "tb_search", symbol: "magnifyingglass", label: "Search")
                ])
            ],
            selectedTabID: "displays"
        )
    }

    private func extractRGBA(_ img: CGImage) -> [UInt8] {
        var rgba = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        rgba.withUnsafeMutableBytes { ptr in
            if let c = CGContext(
                data: ptr.baseAddress,
                width: img.width,
                height: img.height,
                bitsPerComponent: 8,
                bytesPerRow: img.width * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            }
        }
        return rgba
    }

    private func savePNG(_ img: CGImage, to path: String) {
        let url = URL(fileURLWithPath: path)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }

    func testWindowToolbarLayoutOverflowSanitizationHitShieldAndZeroHzSettle() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let toolbar = makeSampleToolbar()
        let vp = CGSize(width: 780, height: 120)

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0)
        ctx.isWindowKey = true
        // Register an underlying content row at zOrder 10 to verify the toolbar hit shield blocks click-through
        ctx.registerHit(HitRegion(id: "under_row", rectPt: CGRect(x: 0, y: 0, width: 780, height: 60), zOrder: 10, role: .button, label: "Row"))
        let layout = toolbar.draw(
            into: ctx,
            viewportPt: vp,
            hoveredID: "toolbar.tab.playback",
            focusedID: "toolbar.tab.displays",
            scrollOffsetY: 32,
            reduceMotion: false
        )
        let scene = ctx.finishScene()

        XCTAssertEqual(layout.barRectPt, CGRect(x: 0, y: 0, width: 780, height: 52))
        XCTAssertEqual(layout.contentTopInsetPt, 52)
        XCTAssertEqual(layout.leadingGroupRectsPt.count, 1)
        XCTAssertEqual(layout.trailingGroupRectsPt.count, 1)
        XCTAssertGreaterThan(layout.centerRectPt.width, 200)

        // Background hit shield prevents click-through on open toolbar whitespace while allowing window drag
        let openPt = CGPoint(x: layout.leadingGroupRectsPt[0].maxX + 24, y: 26)
        let openHit = scene.hitTest(pointPt: openPt)
        XCTAssertEqual(openHit?.id, "window_toolbar_bg")
        XCTAssertEqual(openHit?.role, .group)
        XCTAssertTrue(toolbar.isWindowDragRegion(pointPt: openPt), "Open toolbar whitespace must be draggable")
        XCTAssertFalse(toolbar.isWindowDragRegion(pointPt: CGPoint(x: 24, y: 26)), "Traffic lights must not be window drag region")
        XCTAssertFalse(toolbar.isWindowDragRegion(pointPt: CGPoint(x: layout.leadingGroupRectsPt[0].midX, y: 26)), "Leading button must not be drag region")
        XCTAssertFalse(toolbar.isWindowDragRegion(pointPt: CGPoint(x: layout.centerRectPt.midX, y: 26)), "Center tab bar must not be drag region")
        XCTAssertFalse(toolbar.isWindowDragRegion(pointPt: CGPoint(x: layout.trailingGroupRectsPt[0].midX, y: 26)), "Trailing group must not be drag region")
        XCTAssertFalse(toolbar.isWindowDragRegion(pointPt: CGPoint(x: 200, y: 80)), "Below toolbar band must not be drag region")
        XCTAssertFalse(toolbar.isWindowDragRegion(pointPt: CGPoint(x: CGFloat.nan, y: 26)), "NaN pointer must return false")

        // Stable toggle AXRole across selected == false and selected == true
        XCTAssertEqual(scene.hitRegions.first(where: { $0.id == "tb_sidebar" })?.role, .toggle)
        toolbar.leadingGroups[0].items[0].isSelected = true
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0.016)
        ctx.isWindowKey = false
        _ = toolbar.draw(into: ctx, viewportPt: vp, hoveredID: nil, focusedID: "tb_sidebar", scrollOffsetY: 0)
        let inactiveScene = ctx.finishScene()
        XCTAssertEqual(inactiveScene.hitRegions.first(where: { $0.id == "tb_sidebar" })?.role, .toggle)
        XCTAssertEqual(inactiveScene.hitRegions.first(where: { $0.id == "tb_sidebar" })?.isFocused, false, "Inactive window buttons must suppress keyboard focus ring")

        // Scroll-edge pocket engaged when scrollOffsetY > 0.5, off at 0
        XCTAssertGreaterThan(scene.scrollEdgePocket?.intensity ?? 0, 0.9)
        XCTAssertEqual(inactiveScene.scrollEdgePocket?.intensity ?? 0, 0)

        // Semantic AX toolbar container + hit regions
        XCTAssertTrue(scene.axContainers.contains(where: { $0.id == "window_toolbar" && $0.role == .toolbar }))
        let tabHits = scene.hitRegions.filter { $0.role == .tab }
        XCTAssertEqual(tabHits.count, 4)
        XCTAssertTrue(tabHits.first(where: { $0.id == "toolbar.tab.displays" })?.isSelected == true)
        XCTAssertTrue(tabHits.first(where: { $0.id == "toolbar.tab.displays" })?.isFocused == true)

        // Tab action + real spring motion (must animate for >= 1 frame, then settle to 0 Hz idle)
        XCTAssertTrue(toolbar.handleAction(id: "toolbar.tab.sound"))
        XCTAssertEqual(toolbar.selectedTabID, "sound")
        XCTAssertFalse(toolbar.handleAction(id: "tb_sidebar"))

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0.032, reduceMotion: false)
        ctx.isWindowKey = true
        _ = toolbar.draw(into: ctx, viewportPt: vp, hoveredID: nil, focusedID: nil, scrollOffsetY: 0, reduceMotion: false)
        _ = ctx.finishScene()

        var activeFrames = 0
        var settled = false
        for _ in 0..<240 {
            if toolbar.step(dt: 1.0 / 120.0) {
                activeFrames += 1
            } else {
                settled = true
                break
            }
        }
        XCTAssertGreaterThan(activeFrames, 1, "Tab selection spring must actually animate across frames when reduceMotion is false")
        XCTAssertTrue(settled, "WindowToolbar gliding tab pill spring must settle to 0 Hz idle")

        // Deterministic overflow & exact expected visibility/collapse across aggressive narrow widths (440, 310, 210, 140 pt)
        let narrowExpectations: [(width: CGFloat, leadCount: Int, hasCenter: Bool, trailCount: Int)] = [
            (440, 1, true, 1),
            (310, 1, false, 1),
            (210, 1, false, 0),
            (140, 0, false, 0)
        ]
        for exp in narrowExpectations {
            let narrowVP = CGSize(width: exp.width, height: 120)
            ctx.beginFrame(viewportPt: narrowVP, scale: 2.0, isLightMode: false, time: 0)
            let nl = toolbar.draw(into: ctx, viewportPt: narrowVP, hoveredID: nil, focusedID: nil)
            _ = ctx.finishScene()

            XCTAssertEqual(nl.leadingGroupRectsPt.count, exp.leadCount, "Unexpected leading count at width \(exp.width)")
            XCTAssertEqual(nl.centerRectPt.width > 0, exp.hasCenter, "Unexpected center visibility at width \(exp.width)")
            XCTAssertEqual(nl.trailingGroupRectsPt.count, exp.trailCount, "Unexpected trailing count at width \(exp.width)")

            for r in nl.interactiveRectsPt {
                XCTAssertTrue(r.minX.isFinite && r.width > 0 && r.height > 0, "Rect \(r) must be finite and positive at width \(exp.width)")
                XCTAssertGreaterThanOrEqual(r.minX, nl.trafficLightReservePt.maxX - 0.5, "No toolbar capsule may intrude into traffic lights at width \(exp.width)")
                XCTAssertLessThanOrEqual(r.maxX, exp.width + 0.5, "No toolbar capsule may exceed viewport at width \(exp.width)")
            }
            for i in 0..<nl.interactiveRectsPt.count {
                for j in (i + 1)..<nl.interactiveRectsPt.count {
                    XCTAssertFalse(nl.interactiveRectsPt[i].intersects(nl.interactiveRectsPt[j]),
                                   "Toolbar capsules \(nl.interactiveRectsPt[i]) and \(nl.interactiveRectsPt[j]) must never overlap at width \(exp.width)")
                }
            }
        }

        // Context-only Reduce Motion snaps immediately without animating
        let rmTB = makeSampleToolbar()
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0, reduceMotion: true)
        _ = rmTB.draw(into: ctx, viewportPt: vp, hoveredID: nil, focusedID: nil, reduceMotion: false)
        _ = ctx.finishScene()
        XCTAssertTrue(rmTB.handleAction(id: "toolbar.tab.content"))
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0.016, reduceMotion: true)
        _ = rmTB.draw(into: ctx, viewportPt: vp, hoveredID: nil, focusedID: nil, reduceMotion: false)
        _ = ctx.finishScene()
        XCTAssertFalse(rmTB.step(dt: 1.0 / 120.0), "ctx.reduceMotion == true must snap tab pill immediately to 0 Hz idle")

        // Invalid selectedTabID normalizes to first tab even when narrow viewport collapses center tabs
        let collapsedTB = makeSampleToolbar()
        collapsedTB.selectedTabID = "missing_tab"
        ctx.beginFrame(viewportPt: CGSize(width: 210, height: 120), scale: 2.0, isLightMode: true, time: 0)
        let colLayout = collapsedTB.draw(into: ctx, viewportPt: CGSize(width: 210, height: 120), hoveredID: nil, focusedID: nil)
        _ = ctx.finishScene()
        XCTAssertEqual(colLayout.centerRectPt, .zero)
        XCTAssertEqual(collapsedTB.selectedTabID, "displays", "Invalid selectedTabID must normalize even when collapsed")

        // Fractional viewport / clearance / zero-spacing trailing-group boundary check (must never overlap by 1pt)
        let fracTB = WindowToolbar(
            leadingGroups: [],
            center: .empty,
            trailingGroups: [
                .single(.init(id: "t1", symbol: "square.and.arrow.up", label: "Share")),
                .single(.init(id: "t2", symbol: "magnifyingglass", label: "Search"))
            ]
        )
        fracTB.trafficLightClearancePt = 16.25
        fracTB.trailingMarginPt = 14.0
        fracTB.groupSpacingPt = 0.0
        ctx.beginFrame(viewportPt: CGSize(width: 102.25, height: 60), scale: 2.0, isLightMode: true, time: 0)
        let fracLayout = fracTB.draw(into: ctx, viewportPt: CGSize(width: 102.25, height: 60), hoveredID: nil, focusedID: nil)
        _ = ctx.finishScene()
        for i in 0..<fracLayout.trailingGroupRectsPt.count {
            for j in (i + 1)..<fracLayout.trailingGroupRectsPt.count {
                XCTAssertFalse(fracLayout.trailingGroupRectsPt[i].intersects(fracLayout.trailingGroupRectsPt[j]),
                               "Fractional trailing groups must never overlap: \(fracLayout.trailingGroupRectsPt)")
            }
        }

        // Embedded originPt + clipPt + zOrderBase support (used inside preview cards & Showcase Controls Section 9)
        let embeddedTB = makeSampleToolbar()
        embeddedTB.trafficLightClearancePt = 10
        embeddedTB.trailingMarginPt = 10
        let embOrigin = CGPoint(x: 40, y: 120)
        let embFullRect = CGRect(x: 40, y: 120, width: 420, height: 52)
        // Partial clip: cut off the left half (including leading sidebar button) so hits outside clip must be rejected
        let embPartialClip = CGRect(x: 240, y: 120, width: 220, height: 52)
        ctx.beginFrame(viewportPt: CGSize(width: 600, height: 300), scale: 2.0, isLightMode: true, time: 0)
        let embLayout = embeddedTB.draw(
            into: ctx,
            viewportPt: CGSize(width: 420, height: 52),
            originPt: embOrigin,
            hoveredID: nil,
            focusedID: nil,
            scrollOffsetY: 40,
            clipPt: embPartialClip,
            zOrderBase: 20
        )
        // Simulated Command Palette modal row overlapping the embedded toolbar at zOrder 195 (minZOrder 190)
        let modalOverlayPt = CGPoint(x: embLayout.trailingGroupRectsPt[0].midX, y: embLayout.trailingGroupRectsPt[0].midY)
        ctx.registerHit(HitRegion(id: "cmd_palette_row_0", rectPt: CGRect(x: 200, y: 100, width: 280, height: 90), zOrder: 195, role: .button, label: "Command Row"))
        let embScene = ctx.finishScene()
        XCTAssertEqual(embLayout.barRectPt, embFullRect)
        XCTAssertEqual(embScene.scrollEdgePocket?.intensity ?? 0, 0, "Embedded non-zero-origin toolbars must not engage top-of-window scroll-edge pocket")
        XCTAssertGreaterThanOrEqual(embLayout.leadingGroupRectsPt[0].minX, embOrigin.x)
        XCTAssertLessThanOrEqual(embLayout.trailingGroupRectsPt[0].maxX, embFullRect.maxX + 0.5)
        // Leading button lies outside embPartialClip -> must NOT hit-test!
        let clippedLeadingPt = CGPoint(x: embLayout.leadingGroupRectsPt[0].midX, y: embLayout.leadingGroupRectsPt[0].midY)
        XCTAssertNil(embScene.hitTest(pointPt: clippedLeadingPt), "Clipped-off leading button outside clipPt must reject hits")
        // Modal overlay row at zOrder 195 must outrank embedded toolbar (zOrderBase 20 -> 20/40/50) and win both normal & modal hitTest!
        XCTAssertEqual(embScene.hitTest(pointPt: modalOverlayPt)?.id, "cmd_palette_row_0", "Modal overlay must outrank embedded toolbar")
        XCTAssertEqual(embScene.hitTest(pointPt: modalOverlayPt, minZOrder: 190)?.id, "cmd_palette_row_0", "Embedded toolbar must stay below activeModalMinZOrder (190)")
        let embToolbarHits = embScene.hitRegions.filter { $0.groupID == "window_toolbar" }
        XCTAssertTrue(embToolbarHits.allSatisfy { $0.zOrder < 150 }, "Embedded toolbar hits must stay strictly below Era Scrubber (150) and Command Palette (190)")

        // Fully offscreen clip (CGRect.null) must reject all embedded toolbar hits
        ctx.beginFrame(viewportPt: CGSize(width: 600, height: 300), scale: 2.0, isLightMode: true, time: 0.016)
        _ = embeddedTB.draw(
            into: ctx,
            viewportPt: CGSize(width: 420, height: 52),
            originPt: embOrigin,
            hoveredID: nil,
            focusedID: nil,
            clipPt: .null,
            zOrderBase: 20
        )
        let offscreenScene = ctx.finishScene()
        XCTAssertNil(offscreenScene.hitTest(pointPt: modalOverlayPt), "Offscreen CGRect.null clipPt must reject all embedded toolbar hits")

        // Pathological / non-finite public geometry sanitization (including ultra-short 16pt viewport!)
        let badTB = makeSampleToolbar()
        badTB.selectedTabID = "nonexistent_tab"
        badTB.barHeightPt = .infinity
        badTB.controlHeightPt = 6
        badTB.trafficLightClearancePt = .nan
        badTB.trailingMarginPt = -50
        badTB.groupSpacingPt = .infinity
        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 16), scale: 2.0, isLightMode: true, time: 0)
        let shortLayout = badTB.draw(into: ctx, viewportPt: CGSize(width: 300, height: 16), hoveredID: nil, focusedID: nil, scrollOffsetY: .infinity, zOrderBase: .max)
        let shortScene = ctx.finishScene()
        XCTAssertLessThanOrEqual(shortLayout.barRectPt.height, 16.0, "Toolbar bar height must never exceed viewport height")
        XCTAssertEqual(badTB.selectedTabID, "displays", "Invalid selectedTabID must normalize to first tab")
        XCTAssertEqual(shortScene.scrollEdgePocket?.intensity ?? 0, 0, "Infinite scrollOffsetY must sanitize to 0")
        XCTAssertTrue(shortScene.hitRegions.contains(where: { $0.id == "window_toolbar_bg" && $0.zOrder == Int.max - 30 }), "zOrderBase == Int.max must clamp safely without trapping")
        let _ = try comp.encodeOffscreen(scene: shortScene) // Must encode without trapping!
    }

    func testWindowToolbarMacOS27PixelCalibrationLightAndDarkActiveAndInactive() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        CompositorSharedResources.registerShaderOverride(nil)
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 780, height: 70)
        let dumpDir = ProcessInfo.processInfo.environment["ZEROKIT_TOOLBAR_DUMP_DIR"]

        func renderCase(
            name: String,
            isLight: Bool,
            isKey: Bool,
            hoveredID: String? = nil,
            pressedID: String? = nil,
            focusedID: String? = nil,
            colorful: Bool = false,
            reduceTransparency: Bool = false,
            increaseContrast: Bool = false
        ) throws -> (bytes: [UInt8], width: Int, layout: WindowToolbar.Layout) {
            let tb = makeSampleToolbar()
            ctx.beginFrame(
                viewportPt: vp,
                scale: 2.0,
                isLightMode: isLight,
                time: 0,
                reduceTransparency: reduceTransparency,
                increaseContrast: increaseContrast
            )
            ctx.isWindowKey = isKey
            ctx.backdrop.style = .solid
            ctx.backdrop.baseColor = isLight ? SIMD4(1, 1, 1, 1) : SIMD4(30.0 / 255.0, 30.0 / 255.0, 30.0 / 255.0, 1)
            if colorful {
                let cols: [SIMD4<Float>] = [
                    SIMD4(0.14, 0.48, 0.96, 1),
                    SIMD4(0.92, 0.28, 0.52, 1),
                    SIMD4(0.98, 0.72, 0.18, 1),
                    SIMD4(0.16, 0.78, 0.48, 1)
                ]
                let sw = vp.width / CGFloat(cols.count)
                for (i, c) in cols.enumerated() {
                    ctx.addRect(CGRect(x: CGFloat(i) * sw, y: 0, width: sw + 1, height: vp.height), fill: c, layer: .baseChrome)
                }
            }
            let layout = tb.draw(
                into: ctx,
                viewportPt: vp,
                hoveredID: hoveredID,
                focusedID: focusedID,
                pressedID: pressedID,
                reduceMotion: true
            )
            let scene = ctx.finishScene()
            let (img, _) = try comp.encodeOffscreen(scene: scene)
            if let dumpDir {
                try? FileManager.default.createDirectory(atPath: dumpDir, withIntermediateDirectories: true)
                savePNG(img, to: "\(dumpDir)/\(name).png")
            }
            return (extractRGBA(img), img.width, layout)
        }

        func meanRGB(_ bytes: [UInt8], width: Int, xRange: Range<Int>, yRange: Range<Int>) -> (r: Double, g: Double, b: Double, l: Double) {
            var sr = 0.0, sg = 0.0, sb = 0.0
            var n = 0
            for y in yRange {
                for x in xRange {
                    let off = (y * width + x) * 4
                    sr += Double(bytes[off])
                    sg += Double(bytes[off + 1])
                    sb += Double(bytes[off + 2])
                    n += 1
                }
            }
            let d = Double(max(1, n))
            let r = sr / d, g = sg / d, b = sb / d
            return (r, g, b, (r + g + b) / 3.0)
        }

        // Light Mode suite
        let lightActive = try renderCase(name: "zk_light_active_resting", isLight: true, isKey: true)
        let lightHovered = try renderCase(name: "zk_light_active_hovered", isLight: true, isKey: true, hoveredID: "toolbar.tab.playback")
        let lightPressed = try renderCase(name: "zk_light_active_pressed", isLight: true, isKey: true, pressedID: "tb_sidebar")
        let lightFocused = try renderCase(name: "zk_light_active_focused", isLight: true, isKey: true, focusedID: "toolbar.tab.displays")
        let lightColorful = try renderCase(name: "zk_light_active_colorful", isLight: true, isKey: true, colorful: true)
        let lightRT = try renderCase(name: "zk_light_reduce_transparency", isLight: true, isKey: true, reduceTransparency: true)
        let lightRTPressed = try renderCase(name: "zk_light_rt_pressed", isLight: true, isKey: true, pressedID: "toolbar.tab.displays", reduceTransparency: true)
        let lightInactive = try renderCase(name: "zk_light_inactive", isLight: true, isKey: false)

        // Dark Mode suite
        let darkActive = try renderCase(name: "zk_dark_active_resting", isLight: false, isKey: true)
        let darkHovered = try renderCase(name: "zk_dark_active_hovered", isLight: false, isKey: true, hoveredID: "toolbar.tab.playback")
        let darkPressed = try renderCase(name: "zk_dark_active_pressed", isLight: false, isKey: true, pressedID: "tb_sidebar")
        let darkFocused = try renderCase(name: "zk_dark_active_focused", isLight: false, isKey: true, focusedID: "toolbar.tab.displays")
        let darkColorful = try renderCase(name: "zk_dark_active_colorful", isLight: false, isKey: true, colorful: true)
        let darkInactive = try renderCase(name: "zk_dark_inactive", isLight: false, isKey: false)

        let centerRect = lightActive.layout.centerRectPt
        let sbRect = lightActive.layout.leadingGroupRectsPt[0]
        let cx = Int(centerRect.midX * 2)
        let belowY = Int((centerRect.maxY + 3) * 2)
        let selX = Int((centerRect.minX + 26) * 2)
        let hovX = Int((centerRect.minX + 108) * 2)
        let topPillY = Int((centerRect.minY + 6) * 2)
        let sbX = Int(sbRect.midX * 2)
        let sbTopY = Int((sbRect.minY + 4) * 2)

        // Light Active assertions: whisper shadow, hover darkening, sidebar press darkening, blue focus ring, colorful refraction, RT press delta
        let lightShadow = meanRGB(lightActive.bytes, width: lightActive.width, xRange: (cx - 40)..<(cx + 40), yRange: belowY..<(belowY + 6))
        XCTAssertGreaterThanOrEqual(lightShadow.l, 245.0, "Light active drop shadow must stay whisper-subtle like macOS 27")

        let lightTrackRest = meanRGB(lightActive.bytes, width: lightActive.width, xRange: (hovX - 10)..<(hovX + 10), yRange: topPillY..<(topPillY + 4))
        let lightTrackHov = meanRGB(lightHovered.bytes, width: lightHovered.width, xRange: (hovX - 10)..<(hovX + 10), yRange: topPillY..<(topPillY + 4))
        XCTAssertLessThan(lightTrackHov.l, lightTrackRest.l - 5.0, "Light hovered tab must darken subtly vs resting track")

        let lightSbRest = meanRGB(lightActive.bytes, width: lightActive.width, xRange: (sbX - 8)..<(sbX + 8), yRange: sbTopY..<(sbTopY + 4))
        let lightSbPrs = meanRGB(lightPressed.bytes, width: lightPressed.width, xRange: (sbX - 8)..<(sbX + 8), yRange: sbTopY..<(sbTopY + 4))
        XCTAssertLessThan(lightSbPrs.l, lightSbRest.l - 12.0, "Light pressed sidebar button must darken by ~20/255 like macOS 27")

        let focusRingY = Int((centerRect.minY + 3) * 2)
        let lightFocRing = meanRGB(lightFocused.bytes, width: lightFocused.width, xRange: (selX - 6)..<(selX + 6), yRange: focusRingY..<(focusRingY + 3))
        XCTAssertGreaterThan(lightFocRing.b - lightFocRing.r, 20.0, "Light focused pill must render blue accent focus halo")

        let lightColorPill = meanRGB(lightColorful.bytes, width: lightColorful.width, xRange: (selX - 8)..<(selX + 8), yRange: topPillY..<(topPillY + 4))
        XCTAssertGreaterThan(lightColorPill.r - lightColorPill.g, 20.0, "Light glass over magenta backdrop must refract vivid color through")

        let lightRTSel = meanRGB(lightRT.bytes, width: lightRT.width, xRange: (selX - 10)..<(selX + 10), yRange: topPillY..<(topPillY + 4))
        let lightRTPrsSel = meanRGB(lightRTPressed.bytes, width: lightRTPressed.width, xRange: (selX - 10)..<(selX + 10), yRange: topPillY..<(topPillY + 4))
        XCTAssertLessThan(lightRTPrsSel.l, lightRTSel.l - 5.0, "Reduce Transparency active selected pill must preserve press feedback")

        // Light Inactive assertions
        let lightInactSel = meanRGB(lightInactive.bytes, width: lightInactive.width, xRange: (selX - 10)..<(selX + 10), yRange: topPillY..<(topPillY + 4))
        let lightInactShadow = meanRGB(lightInactive.bytes, width: lightInactive.width, xRange: (cx - 40)..<(cx + 40), yRange: belowY..<(belowY + 6))
        XCTAssertEqual(lightInactSel.l, 220.0, accuracy: 4.0)
        XCTAssertEqual(lightInactShadow.l, 255.0, accuracy: 1.0)

        // Dark Active assertions: lifted pill, hover lift, sidebar press lift, blue focus ring, colorful refraction
        let darkActSel = meanRGB(darkActive.bytes, width: darkActive.width, xRange: (selX - 10)..<(selX + 10), yRange: topPillY..<(topPillY + 4))
        XCTAssertGreaterThan(darkActSel.l, 68.0)

        let darkTrackRest = meanRGB(darkActive.bytes, width: darkActive.width, xRange: (hovX - 10)..<(hovX + 10), yRange: topPillY..<(topPillY + 4))
        let darkTrackHov = meanRGB(darkHovered.bytes, width: darkHovered.width, xRange: (hovX - 10)..<(hovX + 10), yRange: topPillY..<(topPillY + 4))
        XCTAssertGreaterThan(darkTrackHov.l, darkTrackRest.l + 5.0, "Dark hovered tab must brighten subtly vs resting track")

        let darkSbRest = meanRGB(darkActive.bytes, width: darkActive.width, xRange: (sbX - 8)..<(sbX + 8), yRange: sbTopY..<(sbTopY + 4))
        let darkSbPrs = meanRGB(darkPressed.bytes, width: darkPressed.width, xRange: (sbX - 8)..<(sbX + 8), yRange: sbTopY..<(sbTopY + 4))
        XCTAssertGreaterThan(darkSbPrs.l, darkSbRest.l + 12.0, "Dark pressed sidebar button must brighten by ~20/255 like macOS 27")

        let darkFocRing = meanRGB(darkFocused.bytes, width: darkFocused.width, xRange: (selX - 6)..<(selX + 6), yRange: focusRingY..<(focusRingY + 3))
        XCTAssertGreaterThan(darkFocRing.b - darkFocRing.r, 15.0, "Dark focused pill must render blue accent focus halo")

        let darkColorPill = meanRGB(darkColorful.bytes, width: darkColorful.width, xRange: (selX - 8)..<(selX + 8), yRange: topPillY..<(topPillY + 4))
        XCTAssertGreaterThan(darkColorPill.r - darkColorPill.g, 20.0, "Dark glass over magenta backdrop must refract vivid color through")

        // Dark Inactive assertions
        let darkInactSel = meanRGB(darkInactive.bytes, width: darkInactive.width, xRange: (selX - 10)..<(selX + 10), yRange: topPillY..<(topPillY + 4))
        let darkInactShadow = meanRGB(darkInactive.bytes, width: darkInactive.width, xRange: (cx - 40)..<(cx + 40), yRange: belowY..<(belowY + 6))
        XCTAssertEqual(darkInactSel.l, 70.0, accuracy: 4.0)
        XCTAssertEqual(darkInactShadow.l, 30.0, accuracy: 1.5)
    }

    @MainActor
    func testShowcaseControlsScrolledOffSwitchAndEmbeddedToolbarOverlayPrecedence() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let lab = MacOSControlsLab()
        let vp = CGSize(width: 960, height: 650)
        let labRect = CGRect(x: 0, y: 56, width: vp.width, height: vp.height - 56)

        // First draw computes exact scroll extents at 650pt height
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0)
        lab.buildScene(ctx: ctx, rect: labRect, hoveredID: nil, focusedID: nil, showCaret: false, isWindowActive: true, isSplitWithSwiftUI: true)
        _ = ctx.finishScene()

        // Scroll all the way to the bottom so Section 9 (WindowToolbar) is visible and Section 2 (switchOn) scrolls directly underneath the Contrast AX button
        XCTAssertGreaterThan(lab.scroll.maxOffset, 90, "Lab11 at 650pt height must scroll far enough to place switchOn behind Contrast")
        lab.scroll.offset = lab.scroll.maxOffset

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0.016)
        lab.buildScene(ctx: ctx, rect: labRect, hoveredID: nil, focusedID: nil, showCaret: false, isWindowActive: true, isSplitWithSwiftUI: true)
        let scene = ctx.finishScene()

        // 1. All embedded WindowToolbar hits must sit strictly below Era Scrubber (150), Command Palette (190), and Pop-Up Menu (320)
        let tbHits = scene.hitRegions.filter { $0.groupID == "window_toolbar" }
        XCTAssertFalse(tbHits.isEmpty, "Embedded WindowToolbar must register hits when scrolled into view")
        XCTAssertTrue(tbHits.allSatisfy { $0.zOrder < 150 }, "Embedded WindowToolbar hits must stay < 150 (got: \(tbHits.map(\.zOrder)))")

        // 2. Verify geometric overlap: scrolled-off switchOn rect actually lies directly under the Contrast AX button!
        guard let contrastBtn = scene.hitRegions.first(where: { $0.id == "ctrl_ax_contrast" }),
              let switchOnHit = scene.hitRegions.first(where: { $0.id == "ctrl_sw_on" }) else {
            return XCTFail("Expected ctrl_ax_contrast and ctrl_sw_on hit regions")
        }
        let overlapRect = contrastBtn.rectPt.intersection(switchOnHit.rectPt)
        XCTAssertFalse(overlapRect.isNull || overlapRect.isEmpty, "Regression setup requires switchOn rect (\(switchOnHit.rectPt)) to overlap Contrast button (\(contrastBtn.rectPt))")
        let clickPt = CGPoint(x: overlapRect.midX, y: overlapRect.midY)
        let initialSwitchOn = lab.switchOn
        let initialContrast = lab.simIncreaseContrast
        XCTAssertTrue(lab.handlePointerDown(pointPt: clickPt, scene: scene))
        lab.handlePointerUp(pointPt: clickPt, scene: scene)
        XCTAssertEqual(lab.switchOn, initialSwitchOn, "Scrolled-off switchOn overlapping Contrast button must never toggle on header click")
        XCTAssertNotEqual(lab.simIncreaseContrast, initialContrast, "Header Contrast toggle must still fire cleanly")

        // 3. Embedded WindowToolbar tab click inside listClip must still select the tab
        guard let soundTab = scene.hitRegions.first(where: { $0.id == "toolbar.tab.sound" }) else {
            return XCTFail("Expected embedded toolbar.tab.sound hit region")
        }
        let tabPt = CGPoint(x: soundTab.rectPt.midX, y: soundTab.rectPt.midY)
        XCTAssertTrue(lab.handlePointerDown(pointPt: tabPt, scene: scene))
        lab.handlePointerUp(pointPt: tabPt, scene: scene)
        XCTAssertEqual(lab.windowToolbar.selectedTabID, "sound", "Embedded WindowToolbar tab click must select Sound")
    }

    @MainActor
    func testShowcaseControlsSwitchAndSliderDragCommitAndCancel() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let lab = MacOSControlsLab()
        ctx.beginFrame(viewportPt: CGSize(width: 960, height: 1000), scale: 2.0, isLightMode: true, time: 0)
        lab.buildScene(ctx: ctx, rect: CGRect(x: 0, y: 56, width: 960, height: 944), hoveredID: nil, focusedID: nil, showCaret: false, isWindowActive: true, isSplitWithSwiftUI: true)
        let scene = ctx.finishScene()
        let sw = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_sw_on" }).rectPt
        let track = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_slider_cont" }).rectPt

        // Switch: cancel keeps the value, a drag past the midpoint commits, release outside without a drag does not toggle.
        let down = CGPoint(x: sw.maxX - 12, y: sw.midY)
        let left = CGPoint(x: down.x - 18, y: down.y)
        XCTAssertTrue(lab.handlePointerDown(pointPt: down, scene: scene))
        lab.handlePointerDrag(pointPt: left, scene: scene)
        lab.cancelTracking()
        lab.handlePointerUp(pointPt: left, scene: scene)
        XCTAssertTrue(lab.switchOn)
        XCTAssertTrue(lab.handlePointerDown(pointPt: down, scene: scene))
        lab.handlePointerUp(pointPt: CGPoint(x: down.x, y: sw.minY - 200), scene: scene)
        XCTAssertTrue(lab.switchOn)
        XCTAssertTrue(lab.handlePointerDown(pointPt: down, scene: scene))
        lab.handlePointerDrag(pointPt: left, scene: scene)
        lab.handlePointerUp(pointPt: left, scene: scene)
        XCTAssertFalse(lab.switchOn)

        // Slider: cancel restores the pre-drag value, release commits.
        let start = lab.sliderContinuous
        let end = CGPoint(x: track.maxX, y: track.midY)
        XCTAssertTrue(lab.handlePointerDown(pointPt: end, scene: scene))
        XCTAssertEqual(lab.sliderContinuous, 1, accuracy: 1e-4)
        lab.cancelTracking()
        XCTAssertEqual(lab.sliderContinuous, start, accuracy: 1e-4)
        XCTAssertTrue(lab.handlePointerDown(pointPt: end, scene: scene))
        lab.handlePointerUp(pointPt: end, scene: scene)
        XCTAssertEqual(lab.sliderContinuous, 1, accuracy: 1e-4)
    }

    func testWindowToolbarExactAppleXDRGlassClampAndParity() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        CompositorSharedResources.registerShaderOverride(nil)
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        comp.enableEDR = true
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 780, height: 70)

        func renderHalfFloat(isLight: Bool, headroom: Float, backdrop: SIMD4<Float>? = nil) throws -> (rgba: [Float], width: Int, height: Int, layout: WindowToolbar.Layout) {
            let tb = makeSampleToolbar()
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, time: 0, edrHeadroom: headroom)
            ctx.isWindowKey = true
            ctx.backdrop.style = .solid
            ctx.backdrop.baseColor = backdrop ?? (isLight ? SIMD4(1, 1, 1, 1) : SIMD4(30.0 / 255.0, 30.0 / 255.0, 30.0 / 255.0, 1))
            let layout = tb.draw(into: ctx, viewportPt: vp, hoveredID: nil, focusedID: nil, reduceMotion: true)
            let scene = ctx.finishScene()
            let (rgba, w, h, _) = try comp.encodeOffscreenHalfFloat(scene: scene)
            return (rgba, w, h, layout)
        }

        func maxChannel(in rgba: [Float], width: Int, height: Int, xRange: Range<Int>, yRange: Range<Int>) -> Float {
            var m: Float = 0
            for y in max(0, yRange.lowerBound)..<min(height, yRange.upperBound) {
                for x in max(0, xRange.lowerBound)..<min(width, xRange.upperBound) {
                    let off = (y * width + x) * 4
                    m = max(m, rgba[off], rgba[off + 1], rgba[off + 2])
                }
            }
            return m
        }

        // 1. SDR headroom (1.0): WindowToolbar remains strictly SDR-clamped <= 1.0
        let sdrLight = try renderHalfFloat(isLight: true, headroom: 1.0)
        XCTAssertLessThanOrEqual(sdrLight.rgba.max() ?? 0, 1.001, "SDR headroom (1.0) must remain strictly clamped <= 1.0")

        // 2. Light Mode XDR (headroom 2.5 over white 1.0):
        //    Matches Apple macOS 27.2 QuartzCore `glassBackground.inputMaxHeadroom = 1.2` + `vibrantColorMatrix.inputClamp = 1.2`:
        //    subtle top/bottom specular rim (~1.08 encoded = ~1.19x linear SDR white, NEVER blown-out > 1.22!),
        //    crisp dark left/right outer bevel (<= 1.01), and clean glass face interior (<= 1.07).
        let xdrLight = try renderHalfFloat(isLight: true, headroom: 2.5)
        let crL = xdrLight.layout.centerRectPt
        let topMidXL = Int(crL.midX * 2)
        let topYL = Int(crL.minY * 2)
        let midYL = Int(crL.midY * 2)
        let leftEdgeXL = Int(crL.minX * 2)
        let lightTopRimMax = maxChannel(in: xdrLight.rgba, width: xdrLight.width, height: xdrLight.height, xRange: (topMidXL - 10)..<(topMidXL + 10), yRange: (topYL - 2)..<(topYL + 5))
        let lightLeftEdgeMax = maxChannel(in: xdrLight.rgba, width: xdrLight.width, height: xdrLight.height, xRange: (leftEdgeXL - 2)..<(leftEdgeXL + 3), yRange: (midYL - 3)..<(midYL + 3))
        let lightInteriorMax = maxChannel(in: xdrLight.rgba, width: xdrLight.width, height: xdrLight.height, xRange: (topMidXL - 4)..<(topMidXL + 4), yRange: (midYL - 2)..<(midYL + 2))
        XCTAssertGreaterThan(lightTopRimMax, 1.08, "Light XDR top rim should exhibit Apple's shining XDR specular sheen (~1.11, got \(lightTopRimMax))")
        XCTAssertLessThanOrEqual(lightTopRimMax, 1.14, "Light XDR top rim must stay tastefully capped (~1.11, never blazing > 1.14; got \(lightTopRimMax))")
        XCTAssertGreaterThan(lightTopRimMax, lightInteriorMax + 0.06, "Light XDR top rim (\(lightTopRimMax)) must gleam clearly above unclipped glass face interior (\(lightInteriorMax))")
        XCTAssertLessThanOrEqual(lightLeftEdgeMax, 1.032, "Light XDR left/right edge must stay within Apple faceClamp <= 1.0310 (got \(lightLeftEdgeMax))")
        XCTAssertLessThanOrEqual(lightInteriorMax, 1.032, "Light XDR pill interior over pure white must stay within Apple faceClamp <= 1.0310 (MaxLuma=1.0 -> ~1.02, got \(lightInteriorMax))")

        // Verify sculpted Ring Shadow concavity inside the white-backdrop pill (upper +9pt trough clearly darker
        // than lower body ~+26pt, preventing flat uniform solid-white clipping) AND clean side-cap rim rolloff!
        let upperTroughL = maxChannel(in: xdrLight.rgba, width: xdrLight.width, height: xdrLight.height, xRange: (topMidXL - 4)..<(topMidXL + 4), yRange: (topYL + 16)..<(topYL + 22))
        let lowerBodyL = maxChannel(in: xdrLight.rgba, width: xdrLight.width, height: xdrLight.height, xRange: (topMidXL - 4)..<(topMidXL + 4), yRange: (topYL + 48)..<(topYL + 56))
        XCTAssertLessThan(upperTroughL, lowerBodyL - 0.012, "Light XDR pill upper Ring Shadow trough (\(upperTroughL)) must sculpt below lower body (\(lowerBodyL))")
        // Verify curved side-cap white rim ends sooner on the sides (at ~70° on the 18pt radius cap over #F4F4F7 toolbar grey)
        let xdrShowcaseGrey = try renderHalfFloat(isLight: true, headroom: 2.5, backdrop: SIMD4(0.957, 0.957, 0.969, 1.0))
        let crS = xdrShowcaseGrey.layout.centerRectPt
        let capCenterX = Float(crS.minX + crS.height * 0.5) * 2.0
        let capCenterY = Float(crS.midY) * 2.0
        let capRimR = Float(crS.height * 0.5 - 0.5) * 2.0
        let angle70 = Float(70.0 * Double.pi / 180.0)
        let side70X = Int((capCenterX - capRimR * sin(angle70)).rounded())
        let side70Y = Int((capCenterY - capRimR * cos(angle70)).rounded())
        let side70Max = maxChannel(in: xdrShowcaseGrey.rgba, width: xdrShowcaseGrey.width, height: xdrShowcaseGrey.height, xRange: (side70X - 1)..<(side70X + 2), yRange: (side70Y - 1)..<(side70Y + 2))
        XCTAssertLessThan(side70Max, 1.032, "Light XDR pill white rim must roll off cleanly to faceClamp by 70° on the curved side cap (got \(side70Max))")

        // 2b. Light Mode XDR over realistic #E6E6E6 (0.902) Finder/Safari toolbar grey:
        //     - Interior stays softly below 1.0 SDR white (MaxLuma = 0.94 -> ~0.95)
        //     - Top AND bottom 1pt rims extrapolate > 1.0 HDR via QuartzCore's unclamped rimA (1.528)
        //     - Zero dark shadow bleed 3pt above the top edge (offsetY = +6.5pt downward hollow shadow)
        let xdrGrey = try renderHalfFloat(isLight: true, headroom: 2.5, backdrop: SIMD4(0.902, 0.902, 0.902, 1.0))
        let crG = xdrGrey.layout.centerRectPt
        let topMidXG = Int(crG.midX * 2)
        let topYG = Int(crG.minY * 2)
        let botYG = Int(crG.maxY * 2)
        let midYG = Int(crG.midY * 2)
        let greyInterior = maxChannel(in: xdrGrey.rgba, width: xdrGrey.width, height: xdrGrey.height, xRange: (topMidXG - 4)..<(topMidXG + 4), yRange: (midYG - 2)..<(midYG + 2))
        let greyTopRim = maxChannel(in: xdrGrey.rgba, width: xdrGrey.width, height: xdrGrey.height, xRange: (topMidXG - 10)..<(topMidXG + 10), yRange: (topYG - 1)..<(topYG + 4))
        let greyBotRim = maxChannel(in: xdrGrey.rgba, width: xdrGrey.width, height: xdrGrey.height, xRange: (topMidXG - 10)..<(topMidXG + 10), yRange: (botYG - 4)..<(botYG + 1))
        var aboveTopMin: Float = 10.0
        for y in max(0, topYG - 7)..<max(0, topYG - 4) {
            for x in (topMidXG - 8)..<(topMidXG + 8) {
                let off = (y * xdrGrey.width + x) * 4
                aboveTopMin = min(aboveTopMin, xdrGrey.rgba[off], xdrGrey.rgba[off + 1], xdrGrey.rgba[off + 2])
            }
        }
        XCTAssertLessThanOrEqual(greyInterior, 0.985, "Light XDR interior over 0.902 grey must stay softly below 1.0 SDR white (got \(greyInterior))")
        XCTAssertGreaterThan(greyTopRim, 1.02, "Light XDR top 1pt rim over 0.902 grey must extrapolate into HDR > 1.02 (got \(greyTopRim))")
        XCTAssertGreaterThan(greyBotRim, 1.02, "Light XDR bottom 1pt rim over 0.902 grey must extrapolate into HDR > 1.02 (got \(greyBotRim))")
        XCTAssertGreaterThan(greyTopRim, greyInterior + 0.065, "Light XDR top rim (\(greyTopRim)) must pop clearly over interior (\(greyInterior))")
        XCTAssertGreaterThanOrEqual(aboveTopMin, 0.892, "Downward-offset toolbar shadow must not paint a dark halo above the top edge (got \(aboveTopMin))")

        // Verify exact macOS 27.2 active NSToolbar outer dark bevel (`Spread = 96°` XDR -> ~0.866, `SpreadSDR = 106°` SDR -> ~0.818,
        // side cap ~-66/255 across both).
        let topOuterOff = ((topYG - 1) * xdrGrey.width + topMidXG) * 4
        let topOuterVal = xdrGrey.rgba[topOuterOff]
        XCTAssertLessThan(topOuterVal, 0.885, "Light XDR 96° top outer bevel over 0.902 grey should frame the rim cleanly (~0.866, got \(topOuterVal))")
        XCTAssertGreaterThan(topOuterVal, 0.840, "Light XDR 96° top outer bevel must stay cleaner than SDR 106° (~0.866, got \(topOuterVal))")
        let sdrGrey = try renderHalfFloat(isLight: true, headroom: 1.0, backdrop: SIMD4(0.902, 0.902, 0.902, 1.0))
        let sdrTopOuterOff = ((Int(sdrGrey.layout.centerRectPt.minY * 2) - 1) * sdrGrey.width + Int(sdrGrey.layout.centerRectPt.midX * 2)) * 4
        let sdrTopOuterVal = sdrGrey.rgba[sdrTopOuterOff]
        XCTAssertLessThan(sdrTopOuterVal, 0.840, "Light SDR 106° top outer bevel over 0.902 grey should darken by ~-21/255 (~0.82, got \(sdrTopOuterVal))")
        XCTAssertGreaterThan(sdrTopOuterVal, 0.785, "Light SDR 106° top outer bevel must stay crisp, not muddy (got \(sdrTopOuterVal))")
        let leftCapX = Int(crG.minX * 2) - 1
        let leftOuterOff = (midYG * xdrGrey.width + leftCapX) * 4
        let leftOuterVal = xdrGrey.rgba[leftOuterOff]
        XCTAssertLessThan(leftOuterVal, 0.690, "Light left cap outer bevel over 0.902 grey should darken by ~-66/255 (~0.64, got \(leftOuterVal))")
        XCTAssertGreaterThan(leftOuterVal, 0.600, "Light left cap outer bevel must match QuartzCore colorBias=-0.25 (got \(leftOuterVal))")

        // 3. Dark Mode XDR (headroom 2.5):
        //    Over dark #1E1E1E window background, rim stays subtle silvery SDR (<= 0.65, NEVER a neon white HDR ring!).
        //    Over bright saturated color behind the glass, vibrantColorMatrix naturally catches localized XDR glint up to 1.2.
        let xdrDark = try renderHalfFloat(isLight: false, headroom: 2.5)
        let crD = xdrDark.layout.centerRectPt
        let topMidXD = Int(crD.midX * 2)
        let topYD = Int(crD.minY * 2)
        let darkTopRimMax = maxChannel(in: xdrDark.rgba, width: xdrDark.width, height: xdrDark.height, xRange: (topMidXD - 10)..<(topMidXD + 10), yRange: (topYD - 2)..<(topYD + 5))
        XCTAssertLessThanOrEqual(darkTopRimMax, 0.65, "Dark XDR rim over dark #1E1E1E backdrop must stay subtle silvery SDR (got \(darkTopRimMax))")

        let xdrDarkBright = try renderHalfFloat(isLight: false, headroom: 2.5, backdrop: SIMD4(0.1, 0.5, 1.0, 1.0))
        let darkBrightTopRimMax = maxChannel(in: xdrDarkBright.rgba, width: xdrDarkBright.width, height: xdrDarkBright.height, xRange: (topMidXD - 10)..<(topMidXD + 10), yRange: (topYD - 2)..<(topYD + 5))
        XCTAssertGreaterThan(darkBrightTopRimMax, 1.03, "Dark XDR rim over vivid saturated backdrop should lift cleanly into Apple's 1.2 clamp (got \(darkBrightTopRimMax))")
        XCTAssertLessThanOrEqual(darkBrightTopRimMax, 1.21, "Dark XDR rim must never exceed Apple's vibrantColorMatrix inputClamp=1.2 (got \(darkBrightTopRimMax))")

        // 4. Explicit edrSpecularBoost: 0.0 must still override automatic XDR headroom and stay strictly <= 1.0
        ctx.beginFrame(viewportPt: CGSize(width: 220, height: 100), scale: 2.0, isLightMode: true, time: 0, edrHeadroom: 2.5)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0.95, 0.95, 0.95, 1.0)
        ctx.addRect(CGRect(x: 0, y: 0, width: 220, height: 100), fill: SIMD4(1, 1, 1, 1), layer: .cards)
        ctx.addLiquidGlass(CGRect(x: 20, y: 32, width: 180, height: 36), radiusPt: 18, strength: 1.0, edrSpecularBoost: 0.0, layer: .glassChrome)
        let clampedScene = ctx.finishScene()
        let (clampedRGBA, _, _, _) = try comp.encodeOffscreenHalfFloat(scene: clampedScene)
        XCTAssertLessThanOrEqual(clampedRGBA.max() ?? 0, 1.001, "Explicit edrSpecularBoost: 0.0 must clamp <= 1.0 even when edrHeadroom == 2.5")

        // 4b. Showcase historical era (< 4.999) stays strictly SDR <= 1.0 even with withLockedModernChrome and edrHeadroom == 2.5
        let scComp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)
        scComp.enableEDR = true
        let scCtx = RenderContext(atlas: scComp.atlas)
        scCtx.beginFrame(viewportPt: CGSize(width: 220, height: 100), scale: 2.0, isLightMode: true, time: 0, eraProgress: 3.0, eraTimeline: .macOS)
        scCtx.edrHeadroom = 2.5
        scCtx.skipDefaultBackdrop = true
        scCtx.clearColor = SIMD4(1, 1, 1, 1)
        scCtx.addRect(CGRect(x: 0, y: 0, width: 220, height: 100), fill: SIMD4(1, 1, 1, 1), layer: .cards)
        scCtx.withLockedModernChrome {
            scCtx.addLiquidGlass(CGRect(x: 20, y: 32, width: 180, height: 36), radiusPt: 18, strength: 1.0, layer: .glassChrome)
        }
        let histScene = scCtx.finishScene()
        let (histRGBA, _, _, _) = try scComp.encodeOffscreenHalfFloat(scene: histScene)
        XCTAssertLessThanOrEqual(histRGBA.max() ?? 0, 1.001, "Historical eras (< 4.999) must stay strictly SDR <= 1.0 even under withLockedModernChrome and XDR headroom")

        // 5. Deterministic 8-bit headless snapshots: encodeOffscreen must produce identical pixels
        //    regardless of whether compositor.enableEDR is false (SDR host) or true (XDR host).
        let snapTB = makeSampleToolbar()
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0)
        ctx.isWindowKey = true
        ctx.backdrop.style = .solid
        ctx.backdrop.baseColor = SIMD4(1, 1, 1, 1)
        _ = snapTB.draw(into: ctx, viewportPt: vp, hoveredID: nil, focusedID: nil, reduceMotion: true)
        let snapScene = ctx.finishScene()
        comp.enableEDR = false
        let (imgSDRHost, _) = try comp.encodeOffscreen(scene: snapScene)
        comp.enableEDR = true
        let (imgXDRHost, _) = try comp.encodeOffscreen(scene: snapScene)
        XCTAssertEqual(extractRGBA(imgSDRHost), extractRGBA(imgXDRHost), "8-bit headless encodeOffscreen must be bit-identical across compositor.enableEDR = false/true")
    }

    @MainActor
    func testZeroKitWindowStoplightFramesStayTopAnchoredAcrossLiveResize() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available")
        }
        final class MinimalResizeController: ZeroKitPageController {
            var onBuildScene: (() -> Void)?
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
            func buildScene(
                ctx: RenderContext,
                viewportPt: CGSize,
                scale: Float,
                isLightMode: Bool,
                hoveredID: String?,
                focusedID: String?,
                pointerPt: CGPoint?
            ) {
                onBuildScene?()
                ctx.backdrop.style = .solid
                ctx.backdrop.baseColor = SIMD4<Float>(0.94, 0.94, 0.95, 1)
                ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: SIMD4<Float>(0.94, 0.94, 0.95, 1), layer: .baseChrome)
            }
        }

        let win = ZeroKitWindow(contentRect: NSRect(x: 120, y: 120, width: 960, height: 640), title: "Resize Stoplight Parity")
        win.enableUnifiedToolbarChrome(bandHeightPt: 54)
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
        let ctrl = MinimalResizeController()
        canvas.controller = ctrl
        win.contentView = canvas
        win.orderFront(nil)
        win.layoutIfNeeded()
        defer { win.close() }

        let initial = win.nativeStoplightFrames(in: canvas)
        XCTAssertEqual(initial.count, 3)
        let baselineY = initial[0].minY
        XCTAssertGreaterThan(baselineY, 12.0, "Unified toolbar stoplights should sit vertically centered (~19pt), not crammed at top")
        XCTAssertLessThan(baselineY, 26.0)

        // Resize height aggressively under active live resize: `layout()` must synchronously present
        // exactly 1 frame per step (zero paused/torn frames, zero duplicate submissions) while
        // `nativeStoplightFrames(in:)` is ALREADY top-anchored at the exact moment `buildScene` runs!
        var stoplightMinYDuringBuild: [CGFloat] = []
        ctrl.onBuildScene = { [weak win, weak canvas] in
            guard let win, let canvas else { return }
            if let first = win.nativeStoplightFrames(in: canvas).first {
                stoplightMinYDuringBuild.append(first.minY)
            }
        }
        canvas.isProgrammaticLiveResize = true
        let topY = win.frame.maxY
        for h in [760.0, 560.0, 840.0, 640.0] {
            let beforeStep = canvas.synchronousResizeFrames
            stoplightMinYDuringBuild.removeAll()
            win.setFrame(NSRect(x: 120, y: topY - h, width: 1020, height: h), display: true)
            let delta = canvas.synchronousResizeFrames - beforeStep
            XCTAssertEqual(delta, 1, "Resize step to height \(h) must synchronously submit exactly 1 Metal frame via layout() (got \(delta))")
            XCTAssertEqual(stoplightMinYDuringBuild.count, 1, "Expected 1 buildScene capture during resize step to height \(h)")
            if let duringBuildY = stoplightMinYDuringBuild.first {
                XCTAssertEqual(duringBuildY, baselineY, accuracy: 0.5, "Stoplight minY must already be top-anchored DURING buildScene at height \(h) (got \(duringBuildY) vs \(baselineY))")
            }
        }
        // Final restore with `display: false` followed immediately by clearing `isProgrammaticLiveResize`
        // must still flush the pending resize frame cleanly on layout.
        let beforeRestore = canvas.synchronousResizeFrames
        win.setFrame(NSRect(x: 120, y: topY - 700.0, width: 960, height: 700.0), display: false)
        canvas.isProgrammaticLiveResize = false
        win.layoutIfNeeded()
        XCTAssertEqual(canvas.synchronousResizeFrames - beforeRestore, 1, "Deferred display:false resize right before clearing isProgrammaticLiveResize must still present")
    }

    @MainActor
    func testShowcaseWindowStoplightClicksInModernAndHistoricalEras() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available")
        }
        final class CloseSpyDelegate: NSObject, NSWindowDelegate {
            var closeAttempts = 0
            func windowShouldClose(_ sender: NSWindow) -> Bool {
                closeAttempts += 1
                return false
            }
        }
        let win = ZeroKitWindow(contentRect: NSRect(x: 100, y: 100, width: 1320, height: 840), title: "Showcase Stoplight Click")
        win.enableUnifiedToolbarChrome(bandHeightPt: 54)
        let spy = CloseSpyDelegate()
        win.delegate = spy
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1320, height: 840))
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.canvasView = canvas
        ctrl.hostWindow = win
        canvas.controller = ctrl
        win.contentView = canvas
        win.makeKeyAndOrderFront(nil)
        win.layoutIfNeeded()
        _ = canvas.presentSynchronously(force: true)
        defer { win.close() }

        let closeBtn = try XCTUnwrap(win.standardWindowButton(.closeButton))
        let tf = try XCTUnwrap(win.contentView?.superview)
        let ptWin = closeBtn.convert(NSPoint(x: closeBtn.bounds.midX, y: closeBtn.bounds.midY), to: nil)
        let ptTF = tf.convert(ptWin, from: nil)
        let tfHit = tf.hitTest(ptTF)
        XCTAssertTrue(tfHit === closeBtn, "NSThemeFrame hitTest at close stoplight must resolve to the native close button, not ZeroKitCanvasView (got \(String(describing: tfHit)))")
        let ptCanvas = canvas.convert(ptWin, from: nil)
        let stoplights = win.nativeStoplightFrames(in: canvas)
        let sceneHit = canvas.lastScene?.hitTest(pointPt: ptCanvas, minZOrder: nil)
        let isDrag = ctrl.isWindowDragRegion(pointPt: ptCanvas)
        let shouldIntercept = ZeroKitWindow.shouldInterceptTitlebarMouseDown(
            at: ptCanvas,
            bandHeightPt: max(win.unifiedToolbarBandHeightPt, 28),
            scene: canvas.lastScene,
            activeModalMinZOrder: canvas.activeModalMinZOrder,
            nativeButtonsVisible: win.nativeWindowButtonsVisible,
            stoplightFramesPt: stoplights,
            isWindowDragRegion: isDrag
        )
        XCTAssertFalse(shouldIntercept, "Modern mode close stoplight must not be intercepted by titlebar routing")
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: ptWin, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: ptWin, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.02, windowNumber: win.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        // Native AppKit close button enters NSButtonCell's synchronous modal event-tracking loop inside mouseDown;
        // enqueue the matching leftMouseUp on NSApplication BEFORE win.sendEvent(down) so headless CI runners
        // never deadlock waiting for a hardware mouse-up event.
        let app = NSApplication.shared
        app.postEvent(up, atStart: false)
        win.sendEvent(down)
        if let leftoverUp = app.nextEvent(matching: .leftMouseUp, until: nil, inMode: .default, dequeue: true) {
            win.sendEvent(leftoverUp)
        }
        XCTAssertEqual(spy.closeAttempts, 1, "Modern mode close stoplight click must trigger windowShouldClose (intercept=\(shouldIntercept), sceneHit=\(sceneHit?.id ?? "nil"))")

        // Now test Historical era (1997 Platinum, era=1.0)
        ctrl.eraProgress = 1.0
        _ = canvas.presentSynchronously(force: true)
        let histHit = canvas.lastScene?.hitTest(pointPt: ptCanvas, minZOrder: nil)
        XCTAssertEqual(histHit?.id, "outer_win_close")
        let downH = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: ptWin, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.1, windowNumber: win.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 1))
        let upH = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: ptWin, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.12, windowNumber: win.windowNumber, context: nil, eventNumber: 4, clickCount: 1, pressure: 0))
        win.sendEvent(downH)
        win.sendEvent(upH)
        XCTAssertEqual(spy.closeAttempts, 2, "Historical mode close stoplight click must trigger windowShouldClose (histHit=\(histHit?.id ?? "nil"))")

        // Verify historical era suppresses macOS 26 Clear Glass lift lenses (`mode == 7.0`) on pressed switches/sliders
        let histCtx = RenderContext(atlas: canvas.compositor.atlas)
        histCtx.beginFrame(viewportPt: CGSize(width: 320, height: 120), scale: 2.0, isLightMode: true, time: 0)
        histCtx.setEraProgress(1.0)
        _ = histCtx.macSwitch(id: "hist_sw", origin: CGPoint(x: 20, y: 20), progress: 1.0, liftProgress: 1.0, isOn: true, isPressed: true)
        _ = histCtx.macSlider(id: "hist_sl", rect: CGRect(x: 20, y: 64, width: 180, height: 16), value: 0.5, isDragging: true, liftProgress: 1.0)
        let histScene = histCtx.finishScene()
        let histLensCount = histScene.layerUI.flatMap { $0 }.filter { abs($0.params0.z - 7.0) < 0.1 }.count
        XCTAssertEqual(histLensCount, 0, "Historical eras must never emit macOS 26 Clear Glass lift-lens knobs on mouseDown")
    }

    /// Regression test verifying historical era legibility & era adoption in Dark Mode across
    /// Canvas (1984), Vector & EDR (1984), Settings Sidebar (2001 Aqua), Terminal (1984 & 2001),
    /// and Materials Studio (2001 Aqua).
    @MainActor
    func testShowcaseHistoricalEraLegibilityAcrossCanvasVectorSettingsTerminalAndMaterials() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available")
        }
        ShowcaseShaderSource.register()
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        let harness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 1280, height: 800), scale: 2.0, isLightMode: false)

        let dumpDir = ProcessInfo.processInfo.environment["ZK_DUMP_ERA_AUDIT"]
        if let d = dumpDir {
            try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        }
        func capture(_ name: String) throws -> [UInt8] {
            let snap = try harness.renderFrame()
            let img = snap.image
            if let d = dumpDir {
                let url = URL(fileURLWithPath: d).appendingPathComponent("\(name).png")
                let rep = NSBitmapImageRep(cgImage: img)
                try rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            let w = img.width, h = img.height
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            if let cg = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                cg.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            return rgba
        }
        let W = 2560
        func lumaAndChroma(in rgba: [UInt8], xPt: Int, yPt: Int, wPt: Int, hPt: Int) -> (meanLuma: Double, brightFrac: Double, darkFrac: Double, highChromaFrac: Double) {
            var sumL = 0.0
            var bright = 0
            var dark = 0
            var chromaN = 0
            var count = 0
            for y in stride(from: yPt * 2, to: (yPt + hPt) * 2, by: 2) {
                for x in stride(from: xPt * 2, to: (xPt + wPt) * 2, by: 2) {
                    let i = (y * W + x) * 4
                    let r = Double(rgba[i]) / 255.0
                    let g = Double(rgba[i + 1]) / 255.0
                    let b = Double(rgba[i + 2]) / 255.0
                    let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    let c = max(r, max(g, b)) - min(r, min(g, b))
                    sumL += l
                    if l > 0.78 { bright += 1 }
                    if l < 0.22 { dark += 1 }
                    if c > 0.18 { chromaN += 1 }
                    count += 1
                }
            }
            let denom = Double(max(1, count))
            return (sumL / denom, Double(bright) / denom, Double(dark) / denom, Double(chromaN) / denom)
        }

        // 1. Canvas in 1984 System 1 (Dark Mode host): cards & sticky notes must be bright paper with black ink, zero neon arrows!
        ctrl.activeTab = .infiniteCanvas
        ctrl.eraProgress = 0.0
        _ = try harness.renderFrame() // initial fitAll
        let canvas84 = try capture("01_canvas_1984")
        let canvasStats = lumaAndChroma(in: canvas84, xPt: 100, yPt: 120, wPt: 1080, hPt: 600)
        XCTAssertGreaterThan(canvasStats.brightFrac, 0.72, "1984 Canvas cards & notes must stay bright 1-bit paper (not pitch black!), got brightFrac=\(canvasStats.brightFrac)")
        XCTAssertLessThan(canvasStats.highChromaFrac, 0.01, "1984 Canvas Mode 11 arrows & strokes must adopt 1-bit monochrome ink (got highChromaFrac=\(canvasStats.highChromaFrac))")

        // 2. Motion -> Vector & EDR in 1984 System 1: Mode 11 rings, sparkline & Bezier must adopt 1-bit ink + stipple!
        ctrl.activeTab = .beyondCoreAnimation
        ctrl.lab7Motion.mode = .vectorEDR
        ctrl.eraProgress = 0.0
        let vector84 = try capture("02_vector_1984")
        let vecStats = lumaAndChroma(in: vector84, xPt: 40, yPt: 140, wPt: 600, hPt: 580)
        XCTAssertLessThan(vecStats.highChromaFrac, 0.01, "1984 Vector & EDR Mode 11 primitives must adopt 1-bit ink/stipple with zero neon color (got highChromaFrac=\(vecStats.highChromaFrac))")
        XCTAssertGreaterThan(vecStats.darkFrac, 0.015, "1984 Vector & EDR must render visible black ink strokes & stipple")

        // 3. UI Kit -> Settings & Themes in 2001 OS X Aqua (Dark Mode host): Mode 8 Settings sidebar must be light Aqua, NOT dark charcoal!
        ctrl.activeTab = .blueprints
        ctrl.lab15Blueprints.active = .settings
        ctrl.eraProgress = 2.0
        let settings01 = try capture("03_settings_2001_aqua")
        // Settings sidebar sits right of the main 208pt gallery sidebar (~x=250..420, y=260..660)
        let sidebarStats = lumaAndChroma(in: settings01, xPt: 270, yPt: 340, wPt: 140, hPt: 240)
        XCTAssertGreaterThan(sidebarStats.meanLuma, 0.78, "2001 Aqua Settings sidebar must be bright Aqua paper behind black ink (not dark charcoal!), got meanLuma=\(sidebarStats.meanLuma)")

        // 4. UI Kit -> Terminal in 1984 System 1 & 2001 Aqua: light terminal with dark crisp text (zero white-on-white!)
        ctrl.lab15Blueprints.active = .terminal
        ctrl.eraProgress = 0.0
        let term84 = try capture("04_terminal_1984")
        let term84Stats = lumaAndChroma(in: term84, xPt: 250, yPt: 140, wPt: 520, hPt: 240)
        XCTAssertGreaterThan(term84Stats.brightFrac, 0.80, "1984 Terminal must render on crisp white paper")
        XCTAssertGreaterThan(term84Stats.darkFrac, 0.015, "1984 Terminal must render legible dark text (not white-on-white!), got darkFrac=\(term84Stats.darkFrac)")

        ctrl.eraProgress = 2.0
        let term01 = try capture("05_terminal_2001_aqua")
        let term01Stats = lumaAndChroma(in: term01, xPt: 250, yPt: 140, wPt: 520, hPt: 240)
        XCTAssertGreaterThan(term01Stats.brightFrac, 0.80, "2001 Aqua Terminal must render on crisp white paper")
        XCTAssertGreaterThan(term01Stats.darkFrac, 0.010, "2001 Aqua Terminal must render high-contrast dark text, got darkFrac=\(term01Stats.darkFrac)")

        // 5. UI Kit -> Materials Studio in 2001 Aqua: Mode 12 Control Center shell must adopt bright Aqua surface behind black text!
        ctrl.lab15Blueprints.active = .materials
        ctrl.eraProgress = 2.0
        let mat01 = try capture("06_materials_2001_aqua")
        let matStats = lumaAndChroma(in: mat01, xPt: 340, yPt: 260, wPt: 300, hPt: 260)
        XCTAssertGreaterThan(matStats.meanLuma, 0.65, "2001 Aqua Materials Studio Mode 12 shell must adopt bright Aqua surface behind black text, got meanLuma=\(matStats.meanLuma)")
    }
}
