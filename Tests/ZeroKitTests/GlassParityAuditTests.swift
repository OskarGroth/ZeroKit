import CoreGraphics
import Foundation
import Metal
import XCTest
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitMac
import ZeroKitShowcaseKit
import ZeroKitUI

@MainActor
final class GlassParityAuditTests: XCTestCase {
    private static let viewportPt = CGSize(width: 560, height: 320)
    private static let scale: Float = 2.0
    private static let cardRect = CGRect(x: 60, y: 62, width: 440, height: 196)
    private static let pill1 = CGRect(x: 80, y: 204, width: 132, height: 34)
    private static let pill2 = CGRect(x: 222, y: 204, width: 118, height: 34)

    private struct Bitmap {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        func rgb(_ x: Int, _ y: Int) -> SIMD3<Int> {
            let i = (y * width + x) * 4
            return SIMD3<Int>(Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }

        func luma(_ x: Int, _ y: Int) -> Double {
            let p = rgb(x, y)
            return Double(p.x + p.y + p.z) / 3.0
        }

        func maxAbsDiff(from other: Bitmap, rect: (x0: Int, y0: Int, x1: Int, y1: Int)) -> Int {
            var best = 0
            for y in rect.y0..<rect.y1 {
                for x in rect.x0..<rect.x1 {
                    let a = rgb(x, y)
                    let b = other.rgb(x, y)
                    best = max(best, abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z))
                }
            }
            return best
        }
    }

    private func bitmap(from image: CGImage) throws -> Bitmap {
        let w = image.width
        let h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let cs = image.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "GlassParityAuditTests", code: 1)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Bitmap(width: w, height: h, bytes: bytes)
    }

    private func renderGlassScene(
        compositor: Compositor,
        useShowcaseModernEra: Bool,
        isLight: Bool,
        isActive: Bool,
        stepEdge: Bool = false,
        solidGrey: Float = 0.5,
        cardBorderWidthPt: Float = 0
    ) throws -> Bitmap {
        let ctx = RenderContext(atlas: compositor.atlas)
        compositor.atlas.beginFrame(now: 0)
        ctx.beginFrame(viewportPt: Self.viewportPt, scale: Self.scale, isLightMode: isLight, time: 0, isWindowKey: isActive)
        ctx.backdrop.style = .solid
        if useShowcaseModernEra {
            ctx.backdropAuxParams = SIMD2<Float>(5.0, 1.0)
        }

        if stepEdge {
            ctx.addRect(CGRect(x: 0, y: 0, width: 280, height: 320), fill: SIMD4<Float>(0, 0, 0, 1), layer: .baseChrome)
            ctx.addRect(CGRect(x: 280, y: 0, width: 280, height: 320), fill: SIMD4<Float>(1, 1, 1, 1), layer: .baseChrome)
        } else {
            ctx.addRect(CGRect(origin: .zero, size: Self.viewportPt), fill: SIMD4<Float>(solidGrey, solidGrey, solidGrey, 1), layer: .baseChrome)
        }

        if isActive {
            ctx.addSoftShadow(Self.cardRect, radiusPt: 24, sigmaPt: 24, offsetYPt: 8, color: SIMD4<Float>(0, 0, 0, isLight ? 0.12 : 0.18), layer: .glassChrome)
        }
        if cardBorderWidthPt > 0 {
            ctx.addLiquidGlass(Self.cardRect, radiusPt: 24, borderWidthPt: cardBorderWidthPt, strength: 1.0, layer: .glassChrome)
        } else {
            ctx.addLiquidGlass(Self.cardRect, radiusPt: 24, border: .zero, borderWidthPt: 0, strength: 1.0, layer: .glassChrome)
        }
        if isActive {
            ctx.addSoftShadow(Self.pill1, radiusPt: 17, sigmaPt: 4.0, offsetYPt: 8.0, color: SIMD4<Float>(0, 0, 0, 0.012), occluderOpaque: true, layer: .glassChrome)
            ctx.addSoftShadow(Self.pill2, radiusPt: 17, sigmaPt: 4.0, offsetYPt: 8.0, color: SIMD4<Float>(0, 0, 0, 0.012), occluderOpaque: true, layer: .glassChrome)
        }
        ctx.addLiquidGlass(Self.pill1, radiusPt: 17, border: .zero, borderWidthPt: 0, strength: 1.0, isNested: true, layer: .glassChrome)
        ctx.addLiquidGlass(Self.pill2, radiusPt: 17, border: .zero, borderWidthPt: 0, strength: 1.0, isNested: true, layer: .glassChrome)

        let (img, _) = try compositor.encodeOffscreen(scene: ctx.finishScene())
        return try bitmap(from: img)
    }

    func testShowcaseAndCoreShareCanonicalGlassEvaluator() throws {
        XCTAssertTrue(
            ShowcaseShaderSource.source.contains(ZeroKitShaderSource.uiGlassFragmentSource),
            "ShowcaseShaders must compile ZeroKitCore's canonical uiGlassFragmentSource verbatim"
        )
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let coreComp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: nil)
        let scComp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)

        for isLight in [true, false] {
            for isActive in [true, false] {
                let coreBmp = try renderGlassScene(compositor: coreComp, useShowcaseModernEra: false, isLight: isLight, isActive: isActive, stepEdge: true)
                let scBmp = try renderGlassScene(compositor: scComp, useShowcaseModernEra: true, isLight: isLight, isActive: isActive, stepEdge: true)
                let maxDiff = coreBmp.maxAbsDiff(from: scBmp, rect: (116, 120, 1004, 520))
                XCTAssertLessThanOrEqual(
                    maxDiff,
                    2,
                    "Core vs Showcase diverged for isLight=\(isLight) isActive=\(isActive): maxDiff=\(maxDiff)"
                )
            }
        }
    }

    func testSolidMidGreyActiveAndInactiveBevelAndRimParity() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)

        struct Expected {
            let isLight: Bool
            let isActive: Bool
            let card: Double
            let pill: Double
            let cardTopOuter: Double
            let cardTopInner: Double
            let cardLeftOuter: Double
            let pillTopOuter: Double
            let pillTopInner: Double
            let pillLeftOuter: Double
        }

        // Ground-truth macOS 27 live NSGlassEffectView / .glassEffect(.regular) measurements over RGB(0.5, 0.5, 0.5).
        let cases: [Expected] = [
            Expected(isLight: true, isActive: true, card: 203, pill: 228, cardTopOuter: 104, cardTopInner: 232, cardLeftOuter: 64, pillTopOuter: 181, pillTopInner: 255, pillLeftOuter: 135),
            Expected(isLight: true, isActive: false, card: 188, pill: 213, cardTopOuter: 96, cardTopInner: 188, cardLeftOuter: 80, pillTopOuter: 152, pillTopInner: 213, pillLeftOuter: 136),
            Expected(isLight: false, isActive: true, card: 115, pill: 125, cardTopOuter: 120, cardTopInner: 157, cardLeftOuter: 57, pillTopOuter: 115, pillTopInner: 166, pillLeftOuter: 58),
            Expected(isLight: false, isActive: false, card: 110, pill: 115, cardTopOuter: 86, cardTopInner: 110, cardLeftOuter: 66, pillTopOuter: 81, pillTopInner: 116, pillLeftOuter: 68),
        ]

        for c in cases {
            let bmp = try renderGlassScene(compositor: comp, useShowcaseModernEra: true, isLight: c.isLight, isActive: c.isActive, solidGrey: 0.5)
            let label = "light=\(c.isLight) active=\(c.isActive)"
            XCTAssertEqual(bmp.luma(560, 250), c.card, accuracy: 2.5, "card face \(label)")
            XCTAssertEqual(bmp.luma(290, 442), c.pill, accuracy: 2.5, "nested pill face \(label)")
            XCTAssertEqual(bmp.luma(560, 123), c.cardTopOuter, accuracy: 3.0, "card top outer bevel \(label)")
            XCTAssertEqual(bmp.luma(560, 124), c.cardTopInner, accuracy: 3.0, "card top inner rim \(label)")
            XCTAssertEqual(bmp.luma(119, 250), c.cardLeftOuter, accuracy: 3.5, "card left outer bevel \(label)")
            XCTAssertEqual(bmp.luma(290, 407), c.pillTopOuter, accuracy: 3.0, "pill top outer bevel \(label)")
            XCTAssertEqual(bmp.luma(290, 408), c.pillTopInner, accuracy: 3.0, "pill top inner rim \(label)")
            XCTAssertEqual(bmp.luma(159, 442), c.pillLeftOuter, accuracy: 3.5, "pill left outer bevel \(label)")

            // Nested pill must stay brighter than parent card in both active and inactive states.
            XCTAssertGreaterThan(bmp.luma(290, 442), bmp.luma(560, 250) + 4.0, "nested pill lift \(label)")
            // Inactive windows must remove the top specular rim completely (even with the default 0.5pt glass border).
            if !c.isActive {
                XCTAssertLessThanOrEqual(abs(bmp.luma(560, 124) - bmp.luma(560, 250)), 1.5, "inactive card rim suppressed \(label)")
                XCTAssertLessThanOrEqual(abs(bmp.luma(290, 408) - bmp.luma(290, 442)), 1.5, "inactive pill rim suppressed \(label)")
                let bordered = try renderGlassScene(compositor: comp, useShowcaseModernEra: true, isLight: c.isLight, isActive: false, solidGrey: 0.5, cardBorderWidthPt: 0.5)
                XCTAssertLessThanOrEqual(abs(bordered.luma(560, 124) - bordered.luma(560, 250)), 1.5, "inactive bordered card rim suppressed \(label)")
            }
        }
    }

    func testNestedPillTwoStageBlurStepEdgeParity() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: nil)

        // Nested pill2 spans x=[444, 680], crossing the black|white step edge at x=560.
        let lightActive = try renderGlassScene(compositor: comp, useShowcaseModernEra: false, isLight: true, isActive: true, stepEdge: true)
        XCTAssertEqual(lightActive.luma(520, 442), 209, accuracy: 3.5, "light active pill2 x=520")
        XCTAssertEqual(lightActive.luma(560, 442), 228, accuracy: 3.5, "light active pill2 x=560")
        XCTAssertEqual(lightActive.luma(580, 442), 240, accuracy: 3.5, "light active pill2 x=580")
        XCTAssertLessThan(lightActive.luma(520, 250), lightActive.luma(540, 250))
        XCTAssertLessThan(lightActive.luma(540, 250), lightActive.luma(560, 250))

        let darkActive = try renderGlassScene(compositor: comp, useShowcaseModernEra: false, isLight: false, isActive: true, stepEdge: true)
        XCTAssertEqual(darkActive.luma(520, 442), 88, accuracy: 4.0, "dark active pill2 x=520")
        XCTAssertEqual(darkActive.luma(560, 442), 119, accuracy: 4.5, "dark active pill2 x=560")
        XCTAssertEqual(darkActive.luma(620, 442), 130, accuracy: 3.5, "dark active pill2 x=620")

        let darkInactive = try renderGlassScene(compositor: comp, useShowcaseModernEra: false, isLight: false, isActive: false, stepEdge: true)
        XCTAssertEqual(darkInactive.luma(520, 442), 64, accuracy: 3.5, "dark inactive pill2 x=520")
        XCTAssertEqual(darkInactive.luma(560, 442), 106, accuracy: 4.0, "dark inactive pill2 x=560")
        XCTAssertEqual(darkInactive.luma(620, 442), 120, accuracy: 3.5, "dark inactive pill2 x=620")
    }

    func testXDRHeadroomLiftsMaxLumaRimAndTightensBevel() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)

        func renderHalfFloat(edrHeadroom: Float, isActive: Bool) throws -> (rgba: [Float], width: Int) {
            let ctx = RenderContext(atlas: comp.atlas)
            comp.atlas.beginFrame(now: 0)
            ctx.beginFrame(
                viewportPt: Self.viewportPt,
                scale: Self.scale,
                isLightMode: true,
                time: 0,
                isWindowKey: isActive,
                edrHeadroom: edrHeadroom
            )
            ctx.backdrop.style = .solid
            ctx.backdropAuxParams = SIMD2<Float>(5.0, 1.0)
            // Warm mountain midtone matching Lofoten highlight region behind nested pills
            ctx.addRect(CGRect(origin: .zero, size: Self.viewportPt), fill: SIMD4<Float>(0.65, 0.57, 0.57, 1.0), layer: .baseChrome)
            ctx.addLiquidGlass(Self.cardRect, radiusPt: 24, border: .zero, borderWidthPt: 0, strength: 1.0, layer: .glassChrome)
            ctx.addLiquidGlass(Self.pill1, radiusPt: 17, border: .zero, borderWidthPt: 0, strength: 1.0, isNested: true, layer: .glassChrome)
            let out = try comp.encodeOffscreenHalfFloat(scene: ctx.finishScene())
            return (out.rgbaFloat, out.width)
        }

        func rgb(_ buf: (rgba: [Float], width: Int), _ x: Int, _ y: Int) -> (r: Float, g: Float, b: Float) {
            let i = (y * buf.width + x) * 4
            return (buf.rgba[i], buf.rgba[i + 1], buf.rgba[i + 2])
        }

        let sdr = try renderHalfFloat(edrHeadroom: 1.0, isActive: true)
        let xdr = try renderHalfFloat(edrHeadroom: 2.0, isActive: true)
        let xdrInactive = try renderHalfFloat(edrHeadroom: 2.0, isActive: false)

        let sdrPx1 = rgb(sdr, 290, 408)
        let xdrPx1 = rgb(xdr, 290, 408)
        let sdrBevel = rgb(sdr, 290, 407)
        let xdrBevel = rgb(xdr, 290, 407)
        let xdrInactivePx1 = rgb(xdrInactive, 290, 408)
        let xdrInactiveBody = rgb(xdrInactive, 290, 442)

        // SDR remains clamped <= 1.0; XDR lifts all 3 channels of the top 1pt specular rim cleanly above 1.0 HDR
        // via QuartzCore's exact `MaxLuma = 1.0` + `CASDFLayer("@2").gain = 1.2` (`sqrt(1.2) = 1.0954451` matrix scale)
        // + unclamped `rimA` + `rimMatrixClamp = 1.0864` (zero ad-hoc boost), while tightening the top outer dark bevel
        // from `SpreadSDR = 106°` to `Spread = 96°` (`kfhBg`: 0.31 -> 0.13).
        XCTAssertLessThanOrEqual(max(sdrPx1.r, max(sdrPx1.g, sdrPx1.b)), 1.005)
        XCTAssertGreaterThan(xdrPx1.r, 1.10, "XDR pill px1 R must gleam > 1.10 HDR with @2 gain = 1.2")
        XCTAssertGreaterThan(xdrPx1.g, 1.06, "XDR pill px1 G must gleam > 1.06 HDR with @2 gain = 1.2")
        XCTAssertGreaterThan(xdrPx1.b, 1.06, "XDR pill px1 B must gleam > 1.06 HDR with @2 gain = 1.2")
        XCTAssertLessThanOrEqual(xdrPx1.r, 1.205, "XDR pill px1 R must stay capped at maxOutClamp = 1.20")
        XCTAssertGreaterThan(xdrBevel.g, sdrBevel.g + 0.03, "XDR 96-deg top outer bevel must be cleaner than SDR 106-deg bevel")
        // Inactive XDR window still suppresses specular rim completely and clamps Light face <= 1.0.
        XCTAssertLessThanOrEqual(abs(xdrInactivePx1.g - xdrInactiveBody.g), 0.01)
    }

    func testEDRPlusLighterAndPlusDarkerGlyphsClampToSDRRange() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.apple1) else {
            throw XCTSkip("Requires Apple Silicon Metal device")
        }
        let comps: [(String, Compositor)] = [
            ("core", try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)),
            ("showcase", try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride))
        ]

        for (tag, comp) in comps {
            func renderHalfFloat(isLightMode: Bool) throws -> (rgba: [Float], width: Int, height: Int) {
                let ctx = RenderContext(atlas: comp.atlas)
                comp.atlas.beginFrame(now: 0)
                ctx.beginFrame(
                    viewportPt: CGSize(width: 320, height: 140),
                    scale: 2.0,
                    isLightMode: isLightMode,
                    time: 0,
                    isWindowKey: true,
                    edrHeadroom: 4.0
                )
                ctx.backdrop.style = .solid
                ctx.backdropAuxParams = SIMD2<Float>(5.0, 1.0)
                let bg = isLightMode ? SIMD4<Float>(0.75, 0.75, 0.75, 1) : SIMD4<Float>(0.42, 0.42, 0.42, 1)
                ctx.addRect(CGRect(x: 0, y: 0, width: 320, height: 140), fill: bg, layer: .baseChrome)
                ctx.addLiquidGlass(CGRect(x: 20, y: 20, width: 280, height: 100), radiusPt: 24, border: .zero, borderWidthPt: 0, strength: 1.0, layer: .glassChrome)
                let primary = Ink.glassPrimary(isLight: isLightMode)
                ctx.drawText("HELLO WORLD", xPt: 40, yPt: 44, role: .bold, sizePt: 28, color: primary.color, layer: .glassChrome, vibrancy: primary.vibrancy)
                ctx.addRect(CGRect(x: 40, y: 88, width: 140, height: 14), radiusPt: 4, fill: primary.color, layer: .glassChrome, vibrancy: primary.vibrancy)
                let out = try comp.encodeOffscreenHalfFloat(scene: ctx.finishScene())
                return (out.rgbaFloat, out.width, out.height)
            }

            // Dark Mode `.plusLighter` vibrant glyphs + UI over glass must clamp <= 1.005 (never blow out to HDR 1.35+!)
            let dark = try renderHalfFloat(isLightMode: false)
            var maxTextRegion: Float = 0
            for y in 84..<216 {
                for x in 76..<560 {
                    let i = (y * dark.width + x) * 4
                    maxTextRegion = max(maxTextRegion, max(dark.rgba[i], max(dark.rgba[i + 1], dark.rgba[i + 2])))
                }
            }
            XCTAssertGreaterThan(maxTextRegion, 0.95, "[\(tag)] Dark Mode vibrant white glyph/bar must reach crisp 1.0 white")
            XCTAssertLessThanOrEqual(maxTextRegion, 1.005, "[\(tag)] Dark Mode .plusLighter glyphs/UI on .rgba16Float must clamp <= 1.0 (not HDR!)")

            // Light Mode `.plusDarker` vibrant glyphs + UI over glass must clamp >= 0.0 (never negative out-of-gamut!)
            let light = try renderHalfFloat(isLightMode: true)
            var minTextRegion: Float = 10.0
            for y in 84..<216 {
                for x in 76..<560 {
                    let i = (y * light.width + x) * 4
                    minTextRegion = min(minTextRegion, min(light.rgba[i], min(light.rgba[i + 1], light.rgba[i + 2])))
                }
            }
            XCTAssertLessThan(minTextRegion, 0.05, "[\(tag)] Light Mode vibrant dark glyph/bar must reach crisp 0.0 black")
            XCTAssertGreaterThanOrEqual(minTextRegion, -0.001, "[\(tag)] Light Mode .plusDarker glyphs/UI on .rgba16Float must clamp >= 0.0")
        }
    }

    /// Regression guardrail against Liquid Glass drift across `ZeroKitCore` defaults and `ZeroKitUI` atoms/chrome:
    /// - `addLiquidGlass` default `border: nil` must emit zero artificial border normally and auto-enable `borderStrong`
    ///   in Increase Contrast mode.
    /// - `ButtonAtom(.glass)`, `SplitView`, and `DialogPopoverAtom` must emit pure canonical Apple Liquid Glass
    ///   (no opaque `pal.glassTint` washout, no flat `pal.glassBorder` outline, full `1.0` optical strength at rest).
    func testUIKitGlassControlsMatchCanonicalAppleGlassWithZeroTintOrBorderDrift() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable")
        }
        let comp = try Compositor(device: device)
        let ctx = RenderContext(atlas: comp.atlas)

        func glassInstances(in scene: RenderScene) -> [UIInstanceGPU] {
            scene.layerUI.flatMap { $0 }.filter { abs($0.params0.z - 1.0) < 0.01 }
        }

        // 1. Default `addLiquidGlass` border contract (normal vs Increase Contrast)
        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 240), scale: 2.0, isLightMode: false, time: 0)
        ctx.addLiquidGlass(CGRect(x: 40, y: 40, width: 200, height: 44), radiusPt: 22, layer: .glassChrome)
        let normalGlass = try XCTUnwrap(glassInstances(in: ctx.finishScene()).first)
        XCTAssertEqual(normalGlass.fillColor.w, 0.0, accuracy: 0.001, "Default addLiquidGlass must not inject tint")
        XCTAssertEqual(normalGlass.borderColor.w, 0.0, accuracy: 0.001, "Default addLiquidGlass must not inject flat glassBorder")
        XCTAssertEqual(normalGlass.params0.y, 0.0, accuracy: 0.001, "Default addLiquidGlass borderWidth must be 0 in normal mode")

        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 240), scale: 2.0, isLightMode: false, time: 0, increaseContrast: true)
        ctx.addLiquidGlass(CGRect(x: 40, y: 40, width: 200, height: 44), radiusPt: 22, layer: .glassChrome)
        let hcGlass = try XCTUnwrap(glassInstances(in: ctx.finishScene()).first)
        XCTAssertGreaterThan(hcGlass.borderColor.w, 0.25, "Increase Contrast must auto-enable high-contrast border on addLiquidGlass")
        XCTAssertGreaterThanOrEqual(hcGlass.params0.y, 2.0, "Increase Contrast border must be >= 1.0pt (2.0px @2x)")

        // 2. `ButtonAtom(.glass)` at rest in both Dark & Light Mode
        for isLight in [false, true] {
            ctx.beginFrame(viewportPt: CGSize(width: 400, height: 240), scale: 2.0, isLightMode: isLight, time: 0)
            ButtonAtom.draw(
                into: ctx,
                id: "btn_glass",
                title: "Liquid Glass · 0",
                symbol: "drop.fill",
                variant: .glass,
                cornerRadiusPt: 18,
                rectPt: CGRect(x: 80, y: 80, width: 200, height: 36),
                layer: .glassChrome
            )
            let btnGlass = try XCTUnwrap(glassInstances(in: ctx.finishScene()).first)
            XCTAssertEqual(btnGlass.fillColor.w, 0.0, accuracy: 0.001, "ButtonAtom(.glass) must NOT apply opaque pal.glassTint at rest (isLight=\(isLight))")
            XCTAssertEqual(btnGlass.borderColor.w, 0.0, accuracy: 0.001, "ButtonAtom(.glass) must NOT apply flat pal.glassBorder at rest (isLight=\(isLight))")
            XCTAssertGreaterThanOrEqual(btnGlass.params1.y, 0.99, "ButtonAtom(.glass) must run at full 1.0 optical strength")
        }

        // 3. `SplitView` preview glass pill starts at full 1.0 strength with zero artificial border/tint
        let split = SplitView()
        ctx.beginFrame(viewportPt: CGSize(width: 800, height: 500), scale: 2.0, isLightMode: false, time: 0)
        split.draw(into: ctx, boundsPt: CGRect(x: 0, y: 0, width: 800, height: 500), hoveredID: nil)
        let splitGlass = try XCTUnwrap(glassInstances(in: ctx.finishScene()).first)
        XCTAssertEqual(splitGlass.fillColor.w, 0.0, accuracy: 0.001, "SplitView glass pill must not inject tint")
        XCTAssertEqual(splitGlass.borderColor.w, 0.0, accuracy: 0.001, "SplitView glass pill must not inject flat glassBorder")
        XCTAssertGreaterThanOrEqual(splitGlass.params1.y, 0.99, "SplitView default glassFrost must start at 1.0 full Liquid Glass strength")

        // 4. `DialogPopoverAtom.drawToast` renders pure Liquid Glass without pal.glassTint washout
        ctx.beginFrame(viewportPt: CGSize(width: 600, height: 400), scale: 2.0, isLightMode: false, time: 0)
        DialogPopoverAtom.drawToast(into: ctx, title: "Saved", viewportPt: CGSize(width: 600, height: 400))
        let toastGlass = try XCTUnwrap(glassInstances(in: ctx.finishScene()).first)
        XCTAssertEqual(toastGlass.fillColor.w, 0.0, accuracy: 0.001, "DialogPopoverAtom toast must not inject opaque pal.glassTint")
        XCTAssertEqual(toastGlass.borderColor.w, 0.0, accuracy: 0.001, "DialogPopoverAtom toast must not inject flat pal.glassBorder")
    }

    /// Wave 1 regression guardrail:
    /// - `scrollEdgePocketFragment` must never push SDR `[0, 1]` content (pure white or saturated blue) > 1.0 HDR on `.rgba16Float`.
    /// - `ChoiceGroupAtom(.tabs)` and `textEditor(useGlass: true)` must promote glass out of pre-blur `.baseChrome` onto `.glassChrome`.
    /// - `configureTopScrollEdgeEffect` tightens `pocketExtentPt` to `barHeightPt + 16` (`68pt` for `52pt` toolbar).
    /// - `addAppleWindowMaterial` honors `reduceTransparency` and `!isWindowKey` with opaque Mode 0 fallback.
    func testWave1ScrollPocketSDRClampPostBlurPromotionAndWindowMaterialFallbacks() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable")
        }
        let comp = try Compositor(device: device)
        comp.enableEDR = true
        let ctx = RenderContext(atlas: comp.atlas)

        // 1. Scroll-edge pocket over SDR pure white + System Blue on `.rgba16Float` must stay <= 1.005
        for isLight in [true, false] {
            ctx.beginFrame(viewportPt: CGSize(width: 320, height: 180), scale: 2.0, isLightMode: isLight, time: 0, edrHeadroom: 4.0)
            ctx.skipDefaultBackdrop = true
            ctx.clearColor = SIMD4<Float>(1, 1, 1, 1)
            ctx.addRect(CGRect(x: 0, y: 0, width: 160, height: 180), fill: SIMD4<Float>(1, 1, 1, 1), layer: .baseChrome)
            ctx.addRect(CGRect(x: 160, y: 0, width: 160, height: 180), fill: SIMD4<Float>(0.0, 0.478, 1.0, 1.0), layer: .baseChrome)
            ctx.configureTopScrollEdgeEffect(scrollOffsetY: 120, barHeightPt: 52)
            let scene = ctx.finishScene()
            XCTAssertEqual(scene.scrollEdgePocket?.pocketExtentPt ?? 0, 68.0, accuracy: 0.01, "configureTopScrollEdgeEffect must tighten pocketExtentPt to barHeightPt + 16 (68pt)")
            let out = try comp.encodeOffscreenHalfFloat(scene: scene)
            var maxVal: Float = 0
            for y in 0..<140 {
                for x in 0..<out.width {
                    let i = (y * out.width + x) * 4
                    maxVal = max(maxVal, max(out.rgbaFloat[i], max(out.rgbaFloat[i + 1], out.rgbaFloat[i + 2])))
                }
            }
            XCTAssertLessThanOrEqual(maxVal, 1.005, "Scroll-edge pocket must not blow SDR white/blue into HDR > 1.0 (isLight=\(isLight), got \(maxVal))")
        }

        // 2. Pre-blur layer promotion for ChoiceGroupAtom(.tabs) and textEditor(useGlass: true)
        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 200), scale: 2.0, isLightMode: false, time: 0)
        let choices = ChoiceGroupBehavior(groupID: "tabs_test", items: [
            ChoiceGroupBehavior.Item(id: "a", label: "One"),
            ChoiceGroupBehavior.Item(id: "b", label: "Two")
        ], selectedID: "a")
        ChoiceGroupAtom.draw(into: ctx, behavior: choices, rectPt: CGRect(x: 20, y: 20, width: 200, height: 34), style: .tabs)
        let editorState = TextEditorState(text: "Hello glass")
        _ = ctx.textEditor(id: "ed_glass", rect: CGRect(x: 20, y: 70, width: 240, height: 36), state: editorState, placeholder: "Type", multiline: false, useGlass: true)
        let promotedScene = ctx.finishScene()
        let preBlurGlassCount = (0..<RenderLayer.glassChrome.rawValue).reduce(0) { acc, l in
            acc + promotedScene.layerUI[l].filter { abs($0.params0.z - 1.0) < 0.01 }.count
        }
        let postBlurGlassCount = promotedScene.layerUI[RenderLayer.glassChrome.rawValue].filter { abs($0.params0.z - 1.0) < 0.01 }.count
        XCTAssertEqual(preBlurGlassCount, 0, "Glass controls must NEVER emit Mode 1 instances on pre-blur Pass 0 layers")
        XCTAssertEqual(postBlurGlassCount, 2, "Both ChoiceGroupAtom(.tabs) and textEditor(useGlass: true) must promote to .glassChrome")

        // 3. `addAppleWindowMaterial` reduceTransparency & inactive-window fallbacks
        for (rt, key) in [(true, true), (false, false)] {
            ctx.beginFrame(viewportPt: CGSize(width: 300, height: 200), scale: 2.0, isLightMode: false, time: 0, isWindowKey: key, reduceTransparency: rt)
            ctx.addAppleWindowMaterial(CGRect(x: 10, y: 10, width: 200, height: 180), radiusPt: 14, variant: .sidebarGlass)
            let s = ctx.finishScene()
            let mode8 = s.layerUI.flatMap { $0 }.filter { abs($0.params0.z - 8.0) < 0.01 }
            XCTAssertTrue(mode8.isEmpty, "addAppleWindowMaterial must fall back to matte Mode 0 when reduceTransparency=\(rt), isWindowKey=\(key)")
        }
    }

    /// Regression test: Era Scrubber pill on Canvas tab must sit strictly above the Canvas bottom tool dock
    /// and render on `.shellOverlay` so Canvas `.overlay` glyphs never bleed through the Era Scrubber pill.
    func testEraScrubberOnCanvasClearsBottomDockAndRendersOnShellOverlay() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable")
        }
        let comp = try Compositor(device: device)
        let ctx = RenderContext(atlas: comp.atlas)
        let ctrl = ShowcaseController(swiftUIModel: SwiftUIComparisonModel())
        ctrl.activeTab = .infiniteCanvas
        ctrl.showEraScrubber = true

        let vp = CGSize(width: 1280, height: 800)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let scene = ctx.finishScene()

        let eraHit = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == "era_bar_bg" }))
        let toolHit = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == "wb_tool_select" }))
        XCTAssertLessThan(eraHit.rectPt.maxY, toolHit.rectPt.minY, "Era Scrubber bar must sit strictly above the Canvas bottom tool dock with zero overlap")
        XCTAssertFalse(scene.layerUI[RenderLayer.shellOverlay.rawValue].isEmpty, "Era Scrubber must render on .shellOverlay above tab-local .overlay HUDs")
    }

    /// Verifies Mode 7 `uiLensFragmentSource` parity between Core & Showcase and zero ROI allocations at rest.
    func testMode7LiftLensSourceParityAndZeroCostAtRest() throws {
        XCTAssertTrue(
            ShowcaseShaderSource.source.contains(ZeroKitShaderSource.uiLensFragmentSource),
            "ShowcaseShaders must compile ZeroKitCore's canonical uiLensFragmentSource verbatim"
        )
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable")
        }
        let comp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let bar = LiquidGlassTabBar(tabs: [
            .init(id: "library", title: "Library"),
            .init(id: "favorites", title: "Favorites")
        ], selectedID: "library")

        let vp = CGSize(width: 360, height: 120)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        bar.draw(into: ctx, centerXPt: 180, topYPt: 42, hoveredID: nil, focusedID: nil, pressedID: nil, reduceMotion: true)
        let restScene = ctx.finishScene()
        XCTAssertTrue(restScene.liftLenses.isEmpty, "Resting tab bar must emit zero LiftLensRecords")
        _ = try comp.encodeOffscreen(scene: restScene)
        let restAllocCount = comp.lastMetrics.offscreenTargetAllocations

        // Second rest frame must allocate zero additional offscreen targets
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        bar.draw(into: ctx, centerXPt: 180, topYPt: 42, hoveredID: nil, focusedID: nil, pressedID: nil, reduceMotion: true)
        _ = try comp.encodeOffscreen(scene: ctx.finishScene())
        XCTAssertEqual(comp.lastMetrics.offscreenTargetAllocations, restAllocCount)
    }

    /// Verifies lifted tab bar selection lens overflows the 36pt capsule, refracts parent glass + text on Layer >= 3,
    /// stays finite on XDR `.rgba16Float`, honors `reduceTransparency` / `!isWindowKey`, supports RTL scrubbing, Escape rollback, and settles to 0 Hz.
    func testTabBarLiftLensRefractionAccessibilityXDRAndScrubbing() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable")
        }
        let comp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        comp.enableEDR = true
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 360, height: 120)

        for isLight in [false, true] {
            let bar = LiquidGlassTabBar(tabs: [
                .init(id: "library", title: "Library"),
                .init(id: "favorites", title: "Favorites")
            ], selectedID: "library")

            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, time: 0, edrHeadroom: 4.0)
            ctx.backdrop.style = .solid
            ctx.addRect(CGRect(origin: .zero, size: vp), fill: isLight ? SIMD4(0.92, 0.93, 0.95, 1) : SIMD4(0.08, 0.11, 0.15, 1), layer: .baseChrome)
            let restTrack = bar.draw(into: ctx, centerXPt: 180, topYPt: 42, hoveredID: nil, focusedID: nil, pressedID: nil, reduceMotion: true)
            let restImg = try comp.encodeOffscreen(scene: ctx.finishScene()).image
            let restBmp = try bitmap(from: restImg)

            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, time: 0, edrHeadroom: 4.0)
            ctx.backdrop.style = .solid
            ctx.addRect(CGRect(origin: .zero, size: vp), fill: isLight ? SIMD4(0.92, 0.93, 0.95, 1) : SIMD4(0.08, 0.11, 0.15, 1), layer: .baseChrome)
            bar.draw(into: ctx, centerXPt: 180, topYPt: 42, hoveredID: nil, focusedID: nil, pressedID: "tab.library", reduceMotion: true)
            let pressedScene = ctx.finishScene()
            XCTAssertEqual(pressedScene.liftLenses.count, 1, "Pressed tab bar must emit a Pass 1.75 LiftLensRecord (isLight=\(isLight))")
            let pressedImg = try comp.encodeOffscreen(scene: pressedScene).image
            let pressedBmp = try bitmap(from: pressedImg)

            // Verify overflowing glass droplet visibly extends past the 36pt bar top/bottom (y = 40..42pt -> 80..84px)
            let overflowDiff = pressedBmp.maxAbsDiff(
                from: restBmp,
                rect: (Int(restTrack.minX * 2), Int((restTrack.minY - 2) * 2), Int(restTrack.midX * 2), Int(restTrack.minY * 2))
            )
            XCTAssertGreaterThan(overflowDiff, 8, "Lifted tab lens must visibly overflow the 36pt bar top edge (isLight=\(isLight))")

            // Verify XDR half-float output is 100% finite (zero NaN/Inf)
            let hdr = try comp.encodeOffscreenHalfFloat(scene: pressedScene)
            XCTAssertTrue(hdr.rgbaFloat.allSatisfy(\.isFinite), "Pressed tab bar XDR output must have zero NaN/Inf (isLight=\(isLight))")

            // Verify reduceTransparency & inactive window suppress lift lens completely
            for (rt, key) in [(true, true), (false, false)] {
                ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, time: 0, isWindowKey: key, reduceTransparency: rt)
                bar.draw(into: ctx, centerXPt: 180, topYPt: 42, hoveredID: nil, focusedID: nil, pressedID: "tab.library", reduceMotion: true)
                let fallbackScene = ctx.finishScene()
                XCTAssertTrue(fallbackScene.liftLenses.isEmpty, "Lift lens must be suppressed when reduceTransparency=\(rt), isWindowKey=\(key)")
                XCTAssertGreaterThan(fallbackScene.totalGlyphQuads, 0, "Tab labels must remain visible under reduceTransparency=\(rt), isWindowKey=\(key)")
            }
        }

        // Verify RTL scrubbing, Escape rollback, and 0 Hz spring settle
        let rtlBar = LiquidGlassTabBar(tabs: [
            .init(id: "a", title: "Alpha"),
            .init(id: "b", title: "Beta"),
            .init(id: "c", title: "Gamma")
        ], selectedID: "a")
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, isRTL: true)
        let track = rtlBar.draw(into: ctx, centerXPt: 180, topYPt: 42, hoveredID: nil, focusedID: nil, reduceMotion: true)
        _ = ctx.finishScene()
        // In RTL, "Alpha" is on the RIGHT and "Gamma" is on the LEFT; dragging from right to left selects "c"
        XCTAssertTrue(rtlBar.handlePointerDown(at: CGPoint(x: track.maxX - 18, y: track.midY), now: 1.0))
        rtlBar.handlePointerDrag(to: CGPoint(x: track.minX + 18, y: track.midY), now: 1.05)
        XCTAssertEqual(rtlBar.selectedID, "c", "Dragging leftward in RTL must select trailing logical tab 'c'")
        // Escape cancels scrub and rolls back to 'a'
        XCTAssertTrue(rtlBar.handleKeyDown(KeyEvent(keyCode: 53, characters: "\u{1B}", modifiers: [])))
        XCTAssertEqual(rtlBar.selectedID, "a", "Escape must roll back active tab scrub to pre-drag selection")
        XCTAssertFalse(rtlBar.isInteracting)

        // Advance springs until settled (0 Hz idle)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        rtlBar.draw(into: ctx, centerXPt: 180, topYPt: 42, hoveredID: nil, focusedID: nil, reduceMotion: false)
        _ = ctx.finishScene()
        var settled = false
        for _ in 0..<180 {
            if !rtlBar.step(dt: 1.0 / 60.0) { settled = true; break }
        }
        XCTAssertTrue(settled, "LiquidGlassTabBar springs must settle to 0 Hz idle")
    }

    /// Verifies Layer >= 3 (`.overlay` popover) switches & sliders genuinely refract their popover track
    /// via Pass 1.75 ROI capture instead of punching through to Pass 0 background.
    func testPopoverSwitchAndSliderLiftLensRefractsTrackNotPass0Background() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable")
        }
        let comp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 320, height: 180)

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        // Distinct bright green Pass 0 backdrop behind the opaque dark popover
        ctx.addRect(CGRect(origin: .zero, size: vp), fill: SIMD4<Float>(0.0, 0.95, 0.10, 1.0), layer: .baseChrome)
        // Solid opaque dark popover card on `.overlay` (Layer 5)
        let popRect = CGRect(x: 40, y: 20, width: 240, height: 140)
        ctx.addRect(popRect, radiusPt: 14, fill: SIMD4<Float>(0.12, 0.13, 0.16, 1.0), layer: .overlay)
        // Lifted ON switch (blue track) + lifted slider on `.overlay`
        _ = ctx.macSwitch(id: "pop_sw", origin: CGPoint(x: 80, y: 48), progress: 1.0, liftProgress: 1.0, isOn: true, isPressed: true, layer: .overlay)
        _ = ctx.macSlider(id: "pop_sl", rect: CGRect(x: 80, y: 108, width: 160, height: 16), value: 0.5, isDragging: true, liftProgress: 1.0, layer: .overlay)
        let scene = ctx.finishScene()
        XCTAssertEqual(scene.liftLenses.count, 2, "Both popover switch and slider must register Pass 1.75 LiftLensRecords on .overlay")

        let bmp = try bitmap(from: try comp.encodeOffscreen(scene: scene).image)
        // Sample center of lifted switch lens (origin 80,48 -> track midY=60pt -> 120px; lifted thumb center x≈116pt -> 232px)
        let swCenter = bmp.rgb(232, 120)
        XCTAssertGreaterThan(swCenter.z, swCenter.y + 30, "Lifted switch lens inside .overlay popover must refract the blue switch track, not punch through to green Pass 0 (got \(swCenter))")
        // Sample center of lifted slider lens (x=160pt -> 320px, y=116pt -> 232px)
        let slCenter = bmp.rgb(320, 232)
        XCTAssertLessThan(slCenter.y, 175, "Lifted slider lens inside .overlay popover must refract popover/track, not punch through to bright green Pass 0 (got \(slCenter))")
    }

    /// Verifies bottom-edge `ScrollEdgePocket` renders cleanly along the bottom viewport band and stays SDR-clamped on `.rgba16Float`.
    func testMultiEdgeBottomScrollEdgePocket() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable")
        }
        let comp = try Compositor(device: device)
        comp.enableEDR = true
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 300, height: 220)

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 4.0)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(origin: .zero, size: vp), fill: SIMD4<Float>(0.1, 0.1, 0.12, 1), layer: .baseChrome)
        // High-frequency horizontal stripes across top & bottom
        for y in stride(from: 0, to: 220, by: 8) {
            ctx.addRect(CGRect(x: 0, y: CGFloat(y), width: vp.width, height: 4), fill: SIMD4<Float>(0.95, 0.95, 0.98, 1), layer: .baseChrome)
        }
        ctx.configureBottomScrollEdgeEffect(remainingScrollPt: 80, barHeightPt: 56)
        let scene = ctx.finishScene()
        XCTAssertTrue(scene.hasActiveScrollEdgePocket)
        let out = try comp.encodeOffscreenHalfFloat(scene: scene)
        var maxVal: Float = 0
        for v in out.rgbaFloat {
            XCTAssertTrue(v.isFinite)
            maxVal = max(maxVal, v)
        }
        XCTAssertLessThanOrEqual(maxVal, 1.005, "Bottom ScrollEdgePocket must not push SDR stripes past 1.0 HDR")

        let bmp = try bitmap(from: try comp.encodeOffscreen(scene: scene).image)
        // Top stripes must stay crisp (high contrast between y=4px and y=12px), whereas bottom pocket smears stripes smoothly
        let topContrast = abs(bmp.luma(300, 4) - bmp.luma(300, 12))
        let bottomContrast = abs(bmp.luma(300, out.height - 12) - bmp.luma(300, out.height - 20))
        XCTAssertGreaterThan(topContrast, 120, "Top region must remain sharp with bottom-only ScrollEdgePocket")
        XCTAssertLessThan(bottomContrast, topContrast * 0.45, "Bottom ScrollEdgePocket must visibly blur bottom stripes")
    }

    /// Ground-truth pixel-calibrated regression test verified against live macOS 27.0.1 WindowServer
    /// captures and QuartzCore `default.metallib` AIR (`glass_foreground_sdf_lpf`, `glass_background_sdf_all_lpf`).
    func testReverseEngineeredLiftLensesAndInteractiveGlassGroundTruthParity() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device unavailable")
        }
        let comp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let dumpDir = ProcessInfo.processInfo.environment["ZK_DUMP_GT_DIR"]

        func saveIfRequested(_ image: CGImage, name: String) {
            guard let dir = dumpDir, !dir.isEmpty else { return }
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
        }

        // 1. Slider (25x20pt, Black=0.10, zero chromatic aberration), Switch (50x31pt, Black=0),
        //    and Interactive Glass Buttons (.buttonStyle(.glass) & .regular.interactive()) in Dark & Light.
        let vp = CGSize(width: 520, height: 340)
        for isLight in [false, true] {
            let mode = isLight ? "light" : "dark"
            let topBg = isLight
                ? SIMD4<Float>(0.92, 0.93, 0.95, 1.0)
                : SIMD4<Float>(26.0 / 255.0, 32.0 / 255.0, 41.0 / 255.0, 1.0)
            let midGrey = SIMD4<Float>(0.50, 0.50, 0.50, 1.0)

            func renderControls(
                pressSwitch: Bool,
                pressSlider: Bool,
                pressGlassBtn: Bool,
                pressInteractive: Bool
            ) throws -> (CGImage, Bitmap) {
                ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, time: 0, edrHeadroom: 1.0)
                ctx.skipDefaultBackdrop = true
                ctx.addRect(CGRect(x: 0, y: 0, width: vp.width, height: 176), fill: topBg, layer: .baseChrome)
                ctx.addRect(CGRect(x: 0, y: 176, width: vp.width, height: vp.height - 176), fill: midGrey, layer: .baseChrome)

                _ = ctx.macSwitch(
                    id: "gt_sw",
                    origin: CGPoint(x: 240, y: 70),
                    progress: 1.0,
                    liftProgress: pressSwitch ? 1.0 : 0.0,
                    isOn: true,
                    isPressed: pressSwitch,
                    layer: .baseChrome
                )
                _ = ctx.macSlider(
                    id: "gt_sl",
                    rect: CGRect(x: 320, y: 74, width: 160, height: 16),
                    value: 0.5,
                    isDragging: pressSlider,
                    liftProgress: pressSlider ? 1.0 : 0.0,
                    layer: .baseChrome
                )

                // Glass Btn (`119x41pt`, `cr=6` matching SwiftUI `.buttonStyle(.glass)`)
                let btnRect = CGRect(x: 145, y: 236, width: 119, height: 41)
                ctx.pointerPositionPt = CGPoint(x: btnRect.midX, y: btnRect.midY)
                ButtonAtom.draw(
                    into: ctx,
                    id: "gt_btn",
                    title: "Glass Btn",
                    variant: .glass,
                    rectPt: btnRect,
                    isPressed: pressGlassBtn,
                    layer: .glassChrome
                )

                // `.glassEffect(.regular.interactive())` capsule (`102.5x33pt`, `cr=16.5`)
                let intRect = CGRect(x: 280, y: 240, width: 102.5, height: 33)
                let intScale: CGFloat = pressInteractive ? (1.0 + 2.5 / max(intRect.width, intRect.height)) : 1.0
                let drawnIntRect = CGRect(
                    x: intRect.midX - intRect.width * intScale * 0.5,
                    y: intRect.midY - intRect.height * intScale * 0.5,
                    width: intRect.width * intScale,
                    height: intRect.height * intScale
                )
                ctx.addLiquidGlass(
                    drawnIntRect,
                    radiusPt: Float(drawnIntRect.height * 0.5),
                    interactiveBloom: pressInteractive ? 1.0 : 0.0,
                    interactivePointerPt: CGPoint(x: intRect.midX, y: intRect.midY),
                    layer: .glassChrome
                )
                let scene = ctx.finishScene()
                let img = try comp.encodeOffscreen(scene: scene).image
                return (img, try bitmap(from: img))
            }

            let (restImg, restBmp) = try renderControls(pressSwitch: false, pressSlider: false, pressGlassBtn: false, pressInteractive: false)
            let (swImg, swBmp) = try renderControls(pressSwitch: true, pressSlider: false, pressGlassBtn: false, pressInteractive: false)
            let (slImg, slBmp) = try renderControls(pressSwitch: false, pressSlider: true, pressGlassBtn: false, pressInteractive: false)
            let (gbImg, gbBmp) = try renderControls(pressSwitch: false, pressSlider: false, pressGlassBtn: true, pressInteractive: false)
            let (inImg, inBmp) = try renderControls(pressSwitch: false, pressSlider: false, pressGlassBtn: false, pressInteractive: true)
            saveIfRequested(restImg, name: "zk_\(mode)_rest.png")
            saveIfRequested(swImg, name: "zk_\(mode)_switch_pressed.png")
            saveIfRequested(slImg, name: "zk_\(mode)_slider_pressed.png")
            saveIfRequested(gbImg, name: "zk_\(mode)_glassbtn_pressed.png")
            saveIfRequested(inImg, name: "zk_\(mode)_interactive_pressed.png")

            // A) Slider interior FaceColorMatrix Black = 0.10 check (Dark: bg [26,32,41] -> [49,54,62] ±6/255)
            // Slider center: x=400pt (800px), track midY=82pt (164px). Sample 4.5pt above track (y=77.5pt -> 155px).
            let slAbove = slBmp.rgb(800, 155)
            if !isLight {
                XCTAssertEqual(Double(slAbove.x), 49.0, accuracy: 8.0, "Dark slider interior must match Black=0.10 (got \(slAbove))")
                XCTAssertEqual(Double(slAbove.y), 55.0, accuracy: 8.0, "Dark slider interior G must match Black=0.10 (got \(slAbove))")
            } else {
                XCTAssertEqual(Double(slAbove.x), 235.0, accuracy: 10.0, "Light slider interior must stay clean light glass (got \(slAbove))")
            }

            // B) Switch crystal-clear interior Black = 0.0 check (Dark: bg [26,32,41] -> [26,32,41] ±6/255 inside clear halo above track)
            // Switch origin (240, 70), track y=70..94, liftRect y=66.5..97.5 (px 133..195). Sample inside clear top band above track:
            // Actually at x=276pt (552px), y=69pt (138px): just inside top meniscus above track.
            let swTopBg = swBmp.rgb(552, 138)
            if !isLight {
                XCTAssertLessThan(Double(swTopBg.x), 42.0, "Dark switch LiftLayer must stay crystal-clear (Black=0, no smoky haze; got \(swTopBg))")
            }

            // C) `.buttonStyle(.glass)` press polarity: Dark brightens (+20..+42), Light DARKENS (-4..-22 at pointer, -10..-26 far)
            let gbPtrY = 236 * 2 + 18 // above text
            let gbPtrX = (145 + 60) * 2
            let gbFarX = (145 + 12) * 2
            let gbDeltaPtr = gbBmp.luma(gbPtrX, gbPtrY) - restBmp.luma(gbPtrX, gbPtrY)
            let gbDeltaFar = gbBmp.luma(gbFarX, gbPtrY) - restBmp.luma(gbFarX, gbPtrY)
            if !isLight {
                XCTAssertGreaterThan(gbDeltaPtr, 20.0, "Dark .buttonStyle(.glass) press must brighten at pointer (got \(gbDeltaPtr))")
                XCTAssertGreaterThan(gbDeltaPtr, gbDeltaFar + 3.0, "Dark .buttonStyle(.glass) press must peak at pointer (ptr=\(gbDeltaPtr), far=\(gbDeltaFar))")
            } else {
                XCTAssertLessThan(gbDeltaFar, -10.0, "Light .buttonStyle(.glass) press must darken away from pointer (-0.08 wash; got \(gbDeltaFar))")
                XCTAssertGreaterThan(gbDeltaPtr, gbDeltaFar + 2.0, "Light .buttonStyle(.glass) pointer glow must lift center relative to far edge (ptr=\(gbDeltaPtr), far=\(gbDeltaFar))")
            }

            // D) `.glassEffect(.regular.interactive())` press: brightens gently in BOTH Dark (+10..24) & Light (+3..12)
            let inPtrY = 240 * 2 + 14
            let inPtrX = Int((280.0 + 51.0) * 2.0)
            let inDeltaPtr = inBmp.luma(inPtrX, inPtrY) - restBmp.luma(inPtrX, inPtrY)
            if !isLight {
                XCTAssertGreaterThan(inDeltaPtr, 10.0, "Dark .regular.interactive() press must glow at pointer (got \(inDeltaPtr))")
                XCTAssertLessThan(inDeltaPtr, 28.0, "Dark .regular.interactive() press must stay calibrated (got \(inDeltaPtr))")
            } else {
                XCTAssertGreaterThan(inDeltaPtr, 3.0, "Light .regular.interactive() press must glow subtly at pointer (got \(inDeltaPtr))")
                XCTAssertLessThan(inDeltaPtr, 14.0, "Light .regular.interactive() press must stay subtle (got \(inDeltaPtr))")
            }
        }

        // 2. Toolbar Tab Bar (`["Library", "Favorites"]`) held & dragged midway in Dark & Light
        let tbVP = CGSize(width: 420, height: 180)
        for isLight in [false, true] {
            let mode = isLight ? "light" : "dark"
            let barBg = isLight
                ? SIMD4<Float>(253.0 / 255.0, 253.0 / 255.0, 254.0 / 255.0, 1.0)
                : SIMD4<Float>(41.0 / 255.0, 42.0 / 255.0, 43.0 / 255.0, 1.0)
            let bodyBg = isLight
                ? SIMD4<Float>(0.92, 0.93, 0.95, 1.0)
                : SIMD4<Float>(0.095, 0.130, 0.165, 1.0)

            let tabBar = LiquidGlassTabBar(tabs: [
                .init(id: "library", title: "Library"),
                .init(id: "favorites", title: "Favorites")
            ], selectedID: "library")

            func renderTab(modeName: String, pressed: Bool, dragMid: Bool) throws -> (CGImage, Bitmap) {
                ctx.beginFrame(viewportPt: tbVP, scale: 2.0, isLightMode: isLight, time: 0, edrHeadroom: 1.0)
                ctx.skipDefaultBackdrop = true
                ctx.addRect(CGRect(x: 0, y: 0, width: tbVP.width, height: 52), fill: barBg, layer: .baseChrome)
                ctx.addRect(CGRect(x: 0, y: 52, width: tbVP.width, height: tbVP.height - 52), fill: bodyBg, layer: .baseChrome)
                let track = tabBar.draw(into: ctx, centerXPt: 254, topYPt: 8, hoveredID: nil, focusedID: nil, pressedID: pressed ? "tab.library" : nil, reduceMotion: true)
                _ = ctx.finishScene()

                if pressed && dragMid {
                    _ = tabBar.handlePointerDown(at: CGPoint(x: track.minX + 34, y: track.midY), now: 1.0)
                    tabBar.handlePointerDrag(to: CGPoint(x: track.midX, y: track.midY), now: 1.05)
                } else {
                    _ = tabBar.handlePointerUp(cancelled: true)
                }

                ctx.beginFrame(viewportPt: tbVP, scale: 2.0, isLightMode: isLight, time: 0, edrHeadroom: 1.0)
                ctx.skipDefaultBackdrop = true
                ctx.addRect(CGRect(x: 0, y: 0, width: tbVP.width, height: 52), fill: barBg, layer: .baseChrome)
                ctx.addRect(CGRect(x: 0, y: 52, width: tbVP.width, height: tbVP.height - 52), fill: bodyBg, layer: .baseChrome)
                _ = tabBar.draw(into: ctx, centerXPt: 254, topYPt: 8, hoveredID: nil, focusedID: nil, pressedID: pressed ? "tab.library" : nil, reduceMotion: true)
                let scene = ctx.finishScene()
                let img = try comp.encodeOffscreen(scene: scene).image
                saveIfRequested(img, name: "zk_\(mode)_\(modeName).png")
                return (img, try bitmap(from: img))
            }

            _ = try renderTab(modeName: "tbtab_rest", pressed: false, dragMid: false)
            _ = try renderTab(modeName: "tbtab_pressed", pressed: true, dragMid: false)
            let (_, dragBmp) = try renderTab(modeName: "tbtab_dragged", pressed: true, dragMid: true)

            // Verify exact 7-tap `glass_foreground_base` chromatic dispersion appears on the outer meniscus wall
            // when white/black text crosses the meniscus during mid-drag (`max |R-B| > 8/255`).
            var maxChromaSpread: Double = 0
            for y in 16..<88 {
                for x in 420..<590 {
                    let c = dragBmp.rgb(x, y)
                    maxChromaSpread = max(maxChromaSpread, Double(abs(c.x - c.z)))
                }
            }
            XCTAssertGreaterThan(maxChromaSpread, 8.0, "[\(mode)] Dragged TabBar LiftLayer must produce visible 7-tap glassForeground chromatic aberration over crossed text (max |R-B|=\(maxChromaSpread))")
        }
    }

    /// Comprehensive interaction regression test covering 1:1 macOS 27.0.1 pointer physics:
    /// 1. `ControlStateStore.resolveGlassPress` spring swell + `1x -> 4x` expanding post-release glow ripple + `0 Hz` idle settle + Reduce Motion.
    /// 2. `ButtonAtom(.glass)` auto-press activation via `ctx.pressedElementID` even when `isPressed` is omitted.
    /// 3. `WindowToolbar` automatic glass button spring + `1x -> 4x` release ripple lifecycle and `0 Hz` idle settle.
    /// 4. Immediate unselected-tab press-hold glide (with clean Escape/cancel rollback and commit on release) across `LiquidGlassTabBar`, `WindowToolbar`, and `ChoiceGroupBehavior`.
    /// 5. Platform-accurate `SliderBehavior` & `ToggleBehavior` endpoint clamping (`allowsOverscroll: false` on macOS, rubber-band when `true`).
    func testInteractiveGlassPressSpringRippleUnselectedTabGlideAndPlatformOverscroll() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal unavailable")
        }
        let comp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)

        // 1. ControlStateStore.resolveGlassPress lifecycle + 1x -> 4x GPU ripple verification + 0 Hz idle
        let store = ControlStateStore()
        let btnRect = CGRect(x: 60, y: 60, width: 160, height: 34)
        let leftPtr = CGPoint(x: btnRect.minX + 18, y: btnRect.midY)

        var gp = store.resolveGlassPress(id: "gbtn", isPressed: true, pointerPt: leftPtr, reduceMotion: false)
        XCTAssertEqual(gp.pointerPt, leftPtr)
        XCTAssertEqual(gp.rippleProgress, 0.0, accuracy: 0.0001)
        for _ in 0..<25 {
            _ = store.step(dt: 1.0 / 60.0)
            gp = store.resolveGlassPress(id: "gbtn", isPressed: true, pointerPt: leftPtr, reduceMotion: false)
        }
        XCTAssertGreaterThan(gp.pressProgress, 0.90, "Glass button press spring must ramp near 1.0 while held")

        // Release: triggers expanding 1x -> 4x ripple using latched pointerPt
        gp = store.resolveGlassPress(id: "gbtn", isPressed: false, pointerPt: nil, reduceMotion: false)
        XCTAssertGreaterThan(gp.rippleProgress, 0.0, "Release must trigger post-release 1x -> 4x ripple")
        XCTAssertEqual(gp.pointerPt, leftPtr, "Release ripple must stay centered on latched release pointer")
        var ripplePeaked: Float = gp.rippleProgress
        var activeSteps = 0
        for _ in 0..<120 {
            let active = store.step(dt: 1.0 / 60.0)
            gp = store.resolveGlassPress(id: "gbtn", isPressed: false, pointerPt: nil, reduceMotion: false)
            ripplePeaked = max(ripplePeaked, gp.rippleProgress)
            if active { activeSteps += 1 }
        }
        XCTAssertGreaterThan(ripplePeaked, 0.50, "Ripple must advance across 0 -> 1")
        XCTAssertGreaterThan(activeSteps, 10, "Ripple + spring release must animate smoothly across frames")
        XCTAssertFalse(store.step(dt: 1.0 / 60.0), "ControlStateStore must settle to true 0 Hz idle after glass ripple completes")
        XCTAssertEqual(gp.pressProgress, 0.0, accuracy: 0.005)
        XCTAssertEqual(gp.rippleProgress, 0.0, accuracy: 0.0001)

        // Reduce Motion: instant snap, zero ripple
        let rmPressed = store.resolveGlassPress(id: "gbtn_rm", isPressed: true, pointerPt: leftPtr, reduceMotion: true)
        XCTAssertEqual(rmPressed.pressProgress, 1.0, accuracy: 0.001)
        let rmReleased = store.resolveGlassPress(id: "gbtn_rm", isPressed: false, pointerPt: nil, reduceMotion: true)
        XCTAssertEqual(rmReleased.pressProgress, 0.0, accuracy: 0.001)
        XCTAssertEqual(rmReleased.rippleProgress, 0.0, accuracy: 0.0001)

        // GPU pixel check: expanding 1x -> 4x ripple lights up the far-right interior pixel when pointer was on the far left,
        // and settled rest is bit-identical to initial rest.
        let vp = CGSize(width: 280, height: 160)
        func renderGlassBtn(pressP: Float, rippleP: Float, useCtxPressedID: Bool = false) throws -> Bitmap {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
            ctx.skipDefaultBackdrop = true
            ctx.addRect(CGRect(origin: .zero, size: vp), fill: SIMD4<Float>(0.10, 0.13, 0.17, 1.0), layer: .baseChrome)
            if useCtxPressedID {
                ctx.pressedElementID = "gbtn_gpu"
                ctx.pointerPositionPt = leftPtr
                ButtonAtom.draw(
                    into: ctx,
                    id: "gbtn_gpu",
                    title: "",
                    variant: .glass,
                    rectPt: btnRect,
                    layer: .glassChrome
                )
            } else {
                ButtonAtom.draw(
                    into: ctx,
                    id: "gbtn_gpu",
                    title: "",
                    variant: .glass,
                    rectPt: btnRect,
                    isPressed: pressP > 0.5,
                    pressProgress: pressP,
                    rippleProgress: rippleP,
                    pointerPt: leftPtr,
                    layer: .glassChrome
                )
            }
            let scene = ctx.finishScene()
            return try bitmap(from: try comp.encodeOffscreen(scene: scene).image)
        }

        let restBmp = try renderGlassBtn(pressP: 0, rippleP: 0)
        let rippleBmp = try renderGlassBtn(pressP: 0, rippleP: 0.35)
        let settledBmp = try renderGlassBtn(pressP: 0, rippleP: 0)
        let autoPressedBmp = try renderGlassBtn(pressP: 0, rippleP: 0, useCtxPressedID: true)

        // Sample 42pt right of leftPtr (outside 1x press radius 25.5pt, inside 2.05x expanded ripple radius 52.3pt at rippleT=0.35).
        let midRippleX = Int((leftPtr.x + 42) * 2)
        let midY = Int(btnRect.midY * 2)
        let nearX = Int(leftPtr.x * 2)
        XCTAssertGreaterThan(rippleBmp.luma(midRippleX, midY) - restBmp.luma(midRippleX, midY), 1.5, "Post-release 1x -> 4x expanding ripple must brighten interior across the expanded radius")
        XCTAssertGreaterThan(rippleBmp.luma(nearX, midY) - restBmp.luma(nearX, midY), 3.0, "Post-release ripple must still illuminate around the latched release point while fading")
        XCTAssertEqual(restBmp.maxAbsDiff(from: settledBmp, rect: (120, 120, 440, 188)), 0, "Settled glass button must be bit-identical to rest")

        // 2. ButtonAtom(.glass) auto-press via ctx.pressedElementID without explicit isPressed arg
        XCTAssertGreaterThan(autoPressedBmp.luma(nearX, midY) - restBmp.luma(nearX, midY), 18.0, "ButtonAtom(.glass) must automatically show interactive press glow via ctx.pressedElementID")

        // 3. WindowToolbar automatic glass button spring + 1x -> 4x release ripple + 0 Hz settle
        let tb = WindowToolbar(
            leadingGroups: [.init(id: "nav", items: [.init(id: "add", symbol: "plus", title: "Add", label: "Add")])],
            center: .tabs([
                .init(id: "library", title: "Library"),
                .init(id: "favorites", title: "Favorites")
            ]),
            selectedTabID: "library"
        )
        let tbVP = CGSize(width: 680, height: 80)
        func drawTB(pressedID: String?, reduceMotion: Bool = false) {
            ctx.beginFrame(viewportPt: tbVP, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
            ctx.skipDefaultBackdrop = true
            tb.draw(into: ctx, viewportPt: tbVP, hoveredID: nil, focusedID: nil, pressedID: pressedID, reduceMotion: reduceMotion)
            _ = ctx.finishScene()
        }
        drawTB(pressedID: nil)
        drawTB(pressedID: "add")
        for _ in 0..<20 {
            _ = tb.step(dt: 1.0 / 60.0)
            drawTB(pressedID: "add")
        }
        drawTB(pressedID: nil) // triggers post-release ripple
        XCTAssertTrue(tb.step(dt: 1.0 / 60.0), "WindowToolbar must keep animating through glass button 1x -> 4x release ripple")
        for _ in 0..<90 {
            _ = tb.step(dt: 1.0 / 60.0)
            drawTB(pressedID: nil)
        }
        XCTAssertFalse(tb.step(dt: 1.0 / 60.0), "WindowToolbar must settle to 0 Hz idle after glass button ripple completes")

        // 4a. WindowToolbar immediate unselected-tab press-hold glide + Escape cancel rollback + commit
        drawTB(pressedID: nil, reduceMotion: true)
        let favCenterTB = CGPoint(x: tb.lastLayout.centerRectPt.maxX - 30, y: tb.lastLayout.centerRectPt.midY)
        XCTAssertTrue(tb.handlePointerDown(at: favCenterTB, now: 1.0))
        XCTAssertEqual(tb.selectedTabID, "library", "Pressing unselected tab must NOT mutate selectedTabID before release")
        XCTAssertTrue(tb.isScrubbingCenterTabs)
        XCTAssertTrue(tb.handleKeyDown(KeyEvent(keyCode: 53, characters: "", modifiers: [])))
        XCTAssertFalse(tb.isScrubbingCenterTabs)
        XCTAssertEqual(tb.selectedTabID, "library", "Escape must roll back unselected tab press cleanly")
        XCTAssertTrue(tb.handlePointerDown(at: favCenterTB, now: 2.0))
        XCTAssertTrue(tb.handlePointerUp(at: favCenterTB))
        XCTAssertEqual(tb.selectedTabID, "favorites", "Releasing inside pressed unselected tab must commit selection")

        // 4b. LiquidGlassTabBar immediate unselected-tab press-hold lens glide (GPU-verified!)
        let tabBar = LiquidGlassTabBar(tabs: [
            .init(id: "library", title: "Library"),
            .init(id: "favorites", title: "Favorites")
        ], selectedID: "library")
        let barVP = CGSize(width: 420, height: 100)
        func renderBar(pressedID: String? = nil) throws -> (CGRect, Bitmap) {
            ctx.beginFrame(viewportPt: barVP, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
            ctx.skipDefaultBackdrop = true
            ctx.addRect(CGRect(origin: .zero, size: barVP), fill: SIMD4<Float>(0.16, 0.165, 0.17, 1.0), layer: .baseChrome)
            let track = tabBar.draw(into: ctx, centerXPt: 210, topYPt: 20, hoveredID: nil, focusedID: nil, pressedID: pressedID, reduceMotion: true)
            let scene = ctx.finishScene()
            return (track, try bitmap(from: try comp.encodeOffscreen(scene: scene).image))
        }
        let (trackRect, restBarBmp) = try renderBar()
        let favPt = CGPoint(x: trackRect.maxX - 30, y: trackRect.midY)
        XCTAssertTrue(tabBar.handlePointerDown(at: favPt, now: 1.0))
        XCTAssertEqual(tabBar.selectedID, "library", "Unselected tab press must not mutate selectedID until release")
        let (_, holdUnselectedBmp) = try renderBar()
        // The lifted clear glass lens overflows the outer bar above the Favorites tab (y = trackRect.minY - 1pt -> px 38)
        let favX0 = Int((trackRect.midX + 6) * 2)
        let favX1 = Int((trackRect.maxX - 4) * 2)
        let topOverflowDiff = restBarBmp.maxAbsDiff(from: holdUnselectedBmp, rect: (favX0, 34, favX1, 44))
        XCTAssertGreaterThan(topOverflowDiff, 15, "Pressing unselected Favorites tab must immediately glide lifted lens over Favorites (overflow diff=\(topOverflowDiff))")
        _ = tabBar.handlePointerUp(cancelled: true)
        XCTAssertEqual(tabBar.selectedID, "library", "Cancelled press on unselected tab must roll back to Library")
        XCTAssertTrue(tabBar.handlePointerDown(at: favPt, now: 2.0))
        XCTAssertTrue(tabBar.handlePointerUp(at: favPt))
        XCTAssertEqual(tabBar.selectedID, "favorites", "Releasing on pressed unselected tab must commit Favorites")

        // 4c. ChoiceGroupBehavior immediate visualSelectedIndex on unselected press-hold + cancel rollback
        var choice = ChoiceGroupBehavior(groupID: "seg", items: [.init(id: "a", label: "A"), .init(id: "b", label: "B")], selectedID: "a")
        let choiceTrack = CGRect(x: 20, y: 20, width: 200, height: 32)
        let segRects = [
            CGRect(x: 22.5, y: 22.5, width: 97.5, height: 27),
            CGRect(x: 120.0, y: 22.5, width: 97.5, height: 27)
        ]
        XCTAssertTrue(choice.handlePointerDown(at: CGPoint(x: 170, y: 36), segmentRects: segRects, trackRect: choiceTrack, now: 1.0))
        XCTAssertEqual(choice.selectedID, "a")
        XCTAssertEqual(choice.pressedItemID, "b")
        XCTAssertEqual(choice.visualSelectedIndex, 1, "ChoiceGroupBehavior.visualSelectedIndex must immediately target pressed unselected segment")
        _ = choice.handlePointerUp(cancelled: true)
        XCTAssertNil(choice.pressedItemID)
        XCTAssertEqual(choice.visualSelectedIndex, 0)

        // 5. Platform-accurate SliderBehavior & ToggleBehavior allowsOverscroll
        var slider = SliderBehavior(id: "sl", value: 0.5, range: 0...1)
        var toggle = ToggleBehavior(id: "tg", isOn: false)
        #if os(macOS)
        XCTAssertFalse(slider.allowsOverscroll, "macOS SliderBehavior must clamp strictly at endpoints by default (matching NSSlider)")
        XCTAssertFalse(toggle.allowsOverscroll, "macOS ToggleBehavior must clamp strictly at endpoints by default (matching NSSwitch)")
        #endif
        let slTrack = CGRect(x: 20, y: 20, width: 200, height: 24)
        XCTAssertTrue(slider.handlePointerDown(at: CGPoint(x: 120, y: 32), trackRect: slTrack))
        slider.handlePointerDrag(to: CGPoint(x: 420, y: 32), trackRect: slTrack)
        XCTAssertEqual(slider.overscrollPt, 0, accuracy: 0.0001, "With allowsOverscroll == false, slider overscrollPt must stay 0")
        slider.handlePointerUp()

        slider.allowsOverscroll = true
        XCTAssertTrue(slider.handlePointerDown(at: CGPoint(x: 120, y: 32), trackRect: slTrack))
        slider.handlePointerDrag(to: CGPoint(x: 420, y: 32), trackRect: slTrack)
        XCTAssertGreaterThan(slider.overscrollPt, 3.0, "With allowsOverscroll == true, slider must rubber-band past max endpoint")
        slider.handlePointerUp()

        let tgRect = CGRect(x: 20, y: 20, width: 50, height: 24)
        XCTAssertTrue(toggle.handlePointerDown(at: CGPoint(x: 32, y: 32), hitRect: tgRect))
        toggle.handlePointerDrag(to: CGPoint(x: 220, y: 32), travelPt: 22)
        XCTAssertEqual(toggle.overscrollPt, 0, accuracy: 0.0001, "With allowsOverscroll == false, toggle overscrollPt must stay 0")
        toggle.handlePointerUp()

        toggle.allowsOverscroll = true
        XCTAssertTrue(toggle.handlePointerDown(at: CGPoint(x: 32, y: 32), hitRect: tgRect))
        toggle.handlePointerDrag(to: CGPoint(x: 220, y: 32), travelPt: 22)
        XCTAssertGreaterThan(toggle.overscrollPt, 3.0, "With allowsOverscroll == true, toggle must rubber-band past max endpoint")
        toggle.handlePointerUp()

        // 6. GlassEffectContainer: drawMorph (endpoints + mid-morph metaball) & drawCluster (glass + flat fallback)
        for reduceTrans in [false, true] {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
            ctx.skipDefaultBackdrop = true
            ctx.addRect(CGRect(origin: .zero, size: vp), fill: SIMD4<Float>(0.12, 0.14, 0.18, 1.0), layer: .baseChrome)
            ctx.withAccessibilityOverrides(increaseContrast: false, reduceTransparency: reduceTrans) {
                let a = GlassEffectContainer.Capsule(rectPt: CGRect(x: 20, y: 20, width: 72, height: 32), radiusPt: 16)
                let b = GlassEffectContainer.Capsule(rectPt: CGRect(x: 100, y: 20, width: 72, height: 32), radiusPt: 16)
                GlassEffectContainer.drawMorph(into: ctx, from: a, to: b, progress: 0.5, smoothKPt: 18)
                GlassEffectContainer.drawCluster(into: ctx, capsules: [
                    .init(rectPt: CGRect(x: 20, y: 76, width: 64, height: 32), radiusPt: 16),
                    .init(rectPt: CGRect(x: 88, y: 76, width: 64, height: 32), radiusPt: 16)
                ], smoothKPt: 14)
            }
            let containerScene = ctx.finishScene()
            _ = try comp.encodeOffscreen(scene: containerScene)
        }

        // 7. ShowcaseController pointer-driven tab click must route through switchTab() (updating behindWindowMode!)
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        let canvas = try ZeroKitCanvasView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800))
        ctrl.canvasView = canvas
        ctrl.glassLabMode = .desktop
        ctrl.switchTab(.liquidGlassMedia)
        XCTAssertNotEqual(canvas.behindWindowMode, .opaque, "Precondition: Glass -> Desktop Glass must enable non-opaque behindWindowMode")

        // Draw a frame so top tab bar geometry is populated
        let scVP = CGSize(width: 1280, height: 800)
        ctx.beginFrame(viewportPt: scVP, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
        ctrl.buildScene(ctx: ctx, viewportPt: scVP, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let scScene = ctx.finishScene()
        let gridHit = try XCTUnwrap(scScene.hitRegions.first(where: { $0.id == ShowcaseTab.collectionGrid.shortID }))
        let gridPt = CGPoint(x: gridHit.rectPt.midX, y: gridHit.rectPt.midY)
        XCTAssertTrue(ctrl.handlePointerDown(pointPt: gridPt, clickCount: 1, modifiers: []), "Modern top tab press must be claimed")
        ctrl.handlePointerUp(pointPt: gridPt)
        XCTAssertEqual(ctrl.activeTab, .collectionGrid, "Pointer click on Grid tab must switch activeTab")
        XCTAssertEqual(canvas.behindWindowMode, .opaque, "Pointer click off Desktop Glass must call switchTab() and reset behindWindowMode to .opaque")

        // 8. Public API source-compatibility checks (unapplied initializer & method references matching HEAD)
        let _: (String, Bool, Bool) -> ToggleBehavior = ToggleBehavior.init(id:isOn:isDisabled:)
        let _: (String, CheckState, Bool) -> ToggleBehavior = ToggleBehavior.init(id:state:isDisabled:)
        let _: (String, Float, ClosedRange<Float>, Float, Float?, CGFloat, Bool) -> SliderBehavior =
            SliderBehavior.init(id:value:range:step:largeStep:knobWidthPt:isDisabled:)

        // 9. NaN / Inf / extreme offscreen lens & scroll-pocket geometry must never trap
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(origin: .zero, size: vp), fill: SIMD4<Float>(0.1, 0.12, 0.16, 1.0), layer: .baseChrome)
        ctx.addLiftLens(CGRect(x: 1e20, y: 1e20, width: 40, height: 30), radiusPt: 15, style: .controlKnob, lift: 1.0, layer: .glassChrome)
        ctx.addLiftLens(CGRect(x: CGFloat.nan, y: CGFloat.infinity, width: 40, height: 30), radiusPt: 15, style: .controlKnob, lift: 1.0, layer: .glassChrome)
        ctx.setScrollEdgePocket(edge: .top, barHeightPt: .infinity, pocketExtentPt: .infinity, leadingInsetPt: -.infinity, trailingInsetPt: .nan, intensity: 1.0)
        let extremeScene = ctx.finishScene()
        XCTAssertTrue(extremeScene.liftLenses.isEmpty, "Offscreen / non-finite lift lenses must not register ROI passes")
        _ = try comp.encodeOffscreen(scene: extremeScene)

        // 10. Mixed scroll-pocket placements (.beforeGlassChrome top + .afterGlassChrome bottom) with active Layer 3 lifted lens:
        // - Top `.beforeGlassChrome` pocket must NOT blur crisp red Layer 3 chrome in the top band.
        // - Bottom `.afterGlassChrome` pocket MUST blur crisp green Layer 3 stripes in the bottom band even with an active Layer 3 lens!
        let mixVP = CGSize(width: 300, height: 240)
        ctx.beginFrame(viewportPt: mixVP, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(origin: .zero, size: mixVP), fill: SIMD4<Float>(0.08, 0.09, 0.11, 1.0), layer: .baseChrome)
        ctx.setScrollEdgePocket(edge: .top, barHeightPt: 36, pocketExtentPt: 52, intensity: 1.0, placement: .beforeGlassChrome)
        ctx.setScrollEdgePocket(edge: .bottom, barHeightPt: 40, pocketExtentPt: 56, intensity: 1.0, placement: .afterGlassChrome)
        // Top Layer 3 crisp high-contrast stripes (should remain SHARP above `.beforeGlassChrome` pocket!)
        for y in stride(from: 4, to: 32, by: 8) {
            ctx.addRect(CGRect(x: 20, y: CGFloat(y), width: 120, height: 4), fill: SIMD4<Float>(0.95, 0.15, 0.15, 1.0), layer: .glassChrome)
        }
        // Bottom Layer 3 crisp high-contrast stripes (should be BLURRED by `.afterGlassChrome` pocket!)
        for y in stride(from: 196, to: 232, by: 8) {
            ctx.addRect(CGRect(x: 20, y: CGFloat(y), width: 120, height: 4), fill: SIMD4<Float>(0.15, 0.95, 0.25, 1.0), layer: .glassChrome)
        }
        // Simultaneous active Layer 3 lifted lens off to the right
        ctx.addLiftLens(CGRect(x: 210, y: 100, width: 50, height: 30), radiusPt: 15, style: .controlKnob, lift: 1.0, layer: .glassChrome)
        let mixScene = ctx.finishScene()
        let mixBmp = try bitmap(from: try comp.encodeOffscreen(scene: mixScene).image)
        // Sample top red stripe peak vs gap (y=6pt -> 12px vs y=10pt -> 20px, x=80pt -> 160px)
        let topStripeContrast = abs(Double(mixBmp.rgb(160, 12).x) - Double(mixBmp.rgb(160, 20).x))
        // Sample bottom green stripe peak vs gap (y=214pt -> 428px vs y=218pt -> 436px, x=80pt -> 160px)
        let bottomStripeContrast = abs(Double(mixBmp.rgb(160, 428).y) - Double(mixBmp.rgb(160, 436).y))
        XCTAssertGreaterThan(topStripeContrast, 160.0, "Top .beforeGlassChrome pocket must NOT blur Layer 3 chrome (contrast=\(topStripeContrast))")
        XCTAssertLessThan(bottomStripeContrast, topStripeContrast * 0.55, "Bottom .afterGlassChrome pocket MUST blur Layer 3 stripes even with active Layer 3 lifted lens (bottom=\(bottomStripeContrast), top=\(topStripeContrast))")

        // 11. Atomic `withOrderedGroup` painter order with deferred lifted lens:
        // Group A draws a lifted lens on `.glassChrome`; Group B draws an opaque bright blue covering card strictly on top.
        // Group B's opaque card MUST completely cover Group A's lifted lens (zero lens bleed-through!).
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(origin: .zero, size: vp), fill: SIMD4<Float>(0.1, 0.1, 0.1, 1.0), layer: .baseChrome)
        ctx.withOrderedGroup(layer: .glassChrome) {
            ctx.addRect(CGRect(x: 40, y: 40, width: 120, height: 32), radiusPt: 16, fill: SIMD4<Float>(0.95, 0.2, 0.1, 1.0), layer: .glassChrome)
            ctx.addLiftLens(CGRect(x: 60, y: 36, width: 60, height: 40), radiusPt: 20, style: .controlKnob, lift: 1.0, layer: .glassChrome)
        }
        ctx.withOrderedGroup(layer: .glassChrome) {
            ctx.addRect(CGRect(x: 20, y: 20, width: 160, height: 80), fill: SIMD4<Float>(0.0, 0.45, 0.90, 1.0), layer: .glassChrome)
        }
        let ordScene = ctx.finishScene()
        let ordBmp = try bitmap(from: try comp.encodeOffscreen(scene: ordScene).image)
        // Center of Group A's lens is (90pt, 56pt) -> (180px, 112px); must be solid Group B blue (R < 10, B > 215)!
        let covPx = ordBmp.rgb(180, 112)
        XCTAssertLessThan(covPx.x, 10, "Later ordered group opaque card must cover earlier group's lifted lens (got \(covPx))")
        XCTAssertGreaterThan(covPx.z, 215, "Later ordered group opaque card blue channel must remain intact over earlier lens (got \(covPx))")

        // 12. Canonical SliderAtom & ToggleAtom forward overscrollPt visually when allowsOverscroll == true
        var osSlider = SliderBehavior(id: "os_sl", value: 1.0, range: 0...1)
        osSlider.allowsOverscroll = true
        let slAtomRect = CGRect(x: 20, y: 20, width: 200, height: 40)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(origin: .zero, size: vp), fill: SIMD4<Float>(0.12, 0.14, 0.18, 1.0), layer: .baseChrome)
        let atomTrack = SliderAtom.draw(into: ctx, behavior: osSlider, label: "Vol", rectPt: slAtomRect, layer: .glassChrome)
        let baseSliderBmp = try bitmap(from: try comp.encodeOffscreen(scene: ctx.finishScene()).image)

        XCTAssertTrue(osSlider.handlePointerDown(at: CGPoint(x: atomTrack.maxX - 4, y: atomTrack.midY), trackRect: atomTrack))
        osSlider.handlePointerDrag(to: CGPoint(x: atomTrack.maxX + 120, y: atomTrack.midY), trackRect: atomTrack)
        XCTAssertGreaterThan(osSlider.overscrollPt, 3.0)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(origin: .zero, size: vp), fill: SIMD4<Float>(0.12, 0.14, 0.18, 1.0), layer: .baseChrome)
        _ = SliderAtom.draw(into: ctx, behavior: osSlider, label: "Vol", rectPt: slAtomRect, layer: .glassChrome)
        let overscrolledSliderBmp = try bitmap(from: try comp.encodeOffscreen(scene: ctx.finishScene()).image)
        // Lifted overscrolled lens extends past the right end of atomTrack
        let rightDiff = baseSliderBmp.maxAbsDiff(from: overscrolledSliderBmp, rect: (Int((atomTrack.maxX - 2) * 2), Int((atomTrack.minY - 8) * 2), Int((atomTrack.maxX + 12) * 2), Int((atomTrack.maxY + 8) * 2)))
        XCTAssertGreaterThan(rightDiff, 20, "SliderAtom must visually render overscrollPt displacement past max track end (diff=\(rightDiff))")

        // 13. Offset sub-canvas (`withSubCanvas(offsetPt:viewportOverridePt:)`) lifted lens ROI must clamp to root viewport
        let subRootVP = CGSize(width: 1000, height: 400)
        ctx.beginFrame(viewportPt: subRootVP, scale: 2.0, isLightMode: false, time: 0, edrHeadroom: 1.0)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(origin: .zero, size: subRootVP), fill: SIMD4<Float>(0.1, 0.12, 0.16, 1.0), layer: .baseChrome)
        ctx.withSubCanvas(offsetPt: CGPoint(x: 240, y: 0), viewportOverridePt: CGSize(width: 760, height: 400)) {
            // Local x=660 -> global x=900 (> sub-viewport width 760, well inside root width 1000)
            ctx.addLiftLens(CGRect(x: 660, y: 120, width: 50, height: 30), radiusPt: 15, style: .controlKnob, lift: 1.0, layer: .glassChrome)
        }
        let subScene = ctx.finishScene()
        XCTAssertEqual(subScene.liftLenses.count, 1, "Lifted lens near trailing edge of an offset sub-canvas must retain its Pass 1.75 ROI capture")
        if let roi = subScene.liftLenses.first?.roiRectPx {
            XCTAssertGreaterThan(roi.x, 760.0 * 2.0, "Sub-canvas ROI must be in global root pixel coordinates past sub-viewport width")
            XCTAssertGreaterThan(roi.z, 90.0, "Sub-canvas ROI width must not be truncated by sub-viewport width")
        }
        _ = try comp.encodeOffscreen(scene: subScene)
    }
}
