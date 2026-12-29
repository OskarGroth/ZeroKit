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
}
