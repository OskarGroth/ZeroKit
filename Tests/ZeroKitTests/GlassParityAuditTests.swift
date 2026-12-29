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
                let primary = GlyphVibrancy.glassPrimary(isLightMode: isLightMode)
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
}
