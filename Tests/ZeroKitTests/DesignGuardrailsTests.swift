import CoreGraphics
import Foundation
import Metal
import XCTest
@testable import ZeroKitCore
import ZeroKitAutomation
import ZeroKitLintCore
import ZeroKitMac
import ZeroKitTestKit
import ZeroKitUI
import simd

final class DesignGuardrailsTests: XCTestCase {

    // MARK: - 1. ZeroKitLinter Repository & Fixture Verification (CPU-Safe)

    func testZeroKitLintPassesCleanlyOnRepository() {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let report = ZeroKitLinter.lint(rootURL: root)
        XCTAssertGreaterThan(report.filesScanned, 40, "Expected ZeroKitLinter to scan all repository Swift sources")
        XCTAssertTrue(
            report.passed,
            "ZeroKitLinter reported \(report.errorCount) violation(s):\n" + report.diagnostics.map(\.formatted).joined(separator: "\n")
        )
    }

    func testZeroKitLintPositiveAndNegativeFixtures() {
        // 1. forbidden-ui-import
        let badImport = ZeroKitLinter.lintSource(
            "import Foundation\nimport AppKit\nstruct Foo {}\n",
            context: .init(relativePath: "Sources/ZeroKitCore/Foo.swift", isZeroKitRepo: true)
        )
        XCTAssertEqual(badImport.map(\.rule), ["forbidden-ui-import"])

        let commentedImport = ZeroKitLinter.lintSource(
            "// import AppKit\n/* import UIKit\n   /* nested import SwiftUI */\n*/\nlet note = \"import AppKit\"\n",
            context: .init(relativePath: "Sources/ZeroKitCore/Foo.swift", isZeroKitRepo: true)
        )
        XCTAssertTrue(commentedImport.isEmpty, "Comments and string literals must not trigger forbidden-ui-import")

        // 2. showcase-era-leak
        let badEraLeak = ZeroKitLinter.lintSource(
            "let x = AppleUIEra.timeline\n",
            context: .init(relativePath: "Sources/ZeroKitUI/Components/Foo.swift", isZeroKitRepo: true)
        )
        XCTAssertEqual(badEraLeak.map(\.rule), ["showcase-era-leak"])

        // 3. gpu-abi-spi
        let badGPU = ZeroKitLinter.lintSource(
            "public struct SampleGPU { var x: Float }\n",
            context: .init(relativePath: "Sources/ZeroKitCore/Compositor/Sample.swift", isZeroKitRepo: true)
        )
        XCTAssertEqual(badGPU.map(\.rule), ["gpu-abi-spi"])

        let okGPU = ZeroKitLinter.lintSource(
            "@_spi(ZeroKitGPU) public struct SampleGPU { var x: Float }\n",
            context: .init(relativePath: "Sources/ZeroKitCore/Compositor/Sample.swift", isZeroKitRepo: true)
        )
        XCTAssertTrue(okGPU.isEmpty)

        // 4. private-apple-symbol (catches string literals, ignores doc comments!)
        let privateLit = "NSCTFont" + "UIUsageAttribute"
        let badPrivate = ZeroKitLinter.lintSource(
            "let key = \"\(privateLit)\"\n",
            context: .init(relativePath: "Sources/ZeroKitCore/Typography/Test.swift", isZeroKitRepo: true)
        )
        XCTAssertEqual(badPrivate.map(\.rule), ["private-apple-symbol"])

        let caFilterDoc = "/// Calibrated against " + "CA" + "Filter and " + "CABackdrop" + "Layer runtime dumps.\nstruct Ok {}\n"
        let okPrivateComment = ZeroKitLinter.lintSource(
            caFilterDoc,
            context: .init(relativePath: "Sources/ZeroKitCore/Compositor/Test.swift", isZeroKitRepo: true)
        )
        XCTAssertTrue(okPrivateComment.isEmpty, "Doc comments mentioning Apple classes must not false-positive")

        // 5. host-polarity + zk:allow suppression
        let badPolarity = ZeroKitLinter.lintSource(
            "let dark = !ctx.hostIsLightMode\n",
            context: .init(relativePath: "Sources/ZeroKitUI/Components/MyButton.swift", isZeroKitRepo: true)
        )
        XCTAssertEqual(badPolarity.map(\.rule), ["host-polarity"])

        let suppressedPolarity = ZeroKitLinter.lintSource(
            "// zk:allow(host-polarity): intentional host chrome check\nlet dark = !ctx.hostIsLightMode\n",
            context: .init(relativePath: "Sources/ZeroKitUI/Components/MyButton.swift", isZeroKitRepo: true)
        )
        XCTAssertTrue(suppressedPolarity.isEmpty)

        let goodPolarity = ZeroKitLinter.lintSource(
            "let dark = !ctx.palette.isLight\nlet ink = ctx.glassInk(.primary)\n",
            context: .init(relativePath: "Sources/ZeroKitUI/Components/MyButton.swift", isZeroKitRepo: true)
        )
        XCTAssertTrue(goodPolarity.isEmpty)

        // 6. texture-storage-shared (flags unconditional .shared, allows iOS #if branch & zkCPUAccessibleTextureStorageMode)
        let badStorage = ZeroKitLinter.lintSource(
            "let desc = MTLTextureDescriptor()\ndesc.storageMode = .shared\n",
            context: .init(relativePath: "Sources/ZeroKitBlocks/MyBlock.swift", isZeroKitRepo: true)
        )
        XCTAssertEqual(badStorage.map(\.rule), ["texture-storage-shared"])

        let okStorage = ZeroKitLinter.lintSource(
            """
            let desc = MTLTextureDescriptor()
            desc.storageMode = device.zkCPUAccessibleTextureStorageMode
            #if os(iOS)
            desc.storageMode = .shared
            #endif
            let buf = device.makeBuffer(length: 64, options: .storageModeShared)
            """,
            context: .init(relativePath: "Sources/ZeroKitBlocks/MyBlock.swift", isZeroKitRepo: true)
        )
        XCTAssertTrue(okStorage.isEmpty, "Expected zero violations for portable helper, iOS branch, and MTLBuffer .storageModeShared, got: \(okStorage)")

        // 7. inverted-scroll-delta (catches double-negated -deltaY/-deltaX on single/multi-line applyScrollInput & applyShelfScrollWithAlignedSnap, allows direct deltaY, unrelated calls, literals & zk:allow)
        let badScrollY = ZeroKitLinter.lintSource(
            "listScroll.applyScrollInput(delta: -deltaY, phase: phase, momentumPhase: momentumPhase)\n",
            context: .init(relativePath: "Sources/MyApp/Feed.swift", isZeroKitRepo: false)
        )
        XCTAssertEqual(badScrollY.map(\.rule), ["inverted-scroll-delta"])

        let badScrollMultiline = ZeroKitLinter.lintSource(
            """
            shelfScroll.applyScrollInput(
                delta: (-deltaX),
                phase: phase,
                momentumPhase: momentumPhase
            )
            """,
            context: .init(relativePath: "Sources/MyApp/Shelf.swift", isZeroKitRepo: false)
        )
        XCTAssertEqual(badScrollMultiline.map(\.rule), ["inverted-scroll-delta"])

        let badShelfSnapAndParens = ZeroKitLinter.lintSource(
            """
            shelfScroll.applyShelfScrollWithAlignedSnap(delta: -(deltaX), phase: phase, momentumPhase: momentumPhase, cardStridePt: 220)
            listScroll.applyScrollInput(delta: -(deltaY), phase: phase, momentumPhase: momentumPhase)
            """,
            context: .init(relativePath: "Sources/MyApp/Shelf.swift", isZeroKitRepo: false)
        )
        XCTAssertEqual(badShelfSnapAndParens.map(\.rule), ["inverted-scroll-delta", "inverted-scroll-delta"])

        let okScroll = ZeroKitLinter.lintSource(
            """
            listScroll.applyScrollInput(delta: deltaY, phase: phase, momentumPhase: momentumPhase)
            parallax.nudge(delta: -deltaY)
            listScroll.applyScrollInput(delta: deltaY, phase: phase, momentumPhase: momentumPhase); other.nudge(delta: -deltaY)
            shelfScroll.applyScrollInput(delta: deltaX * dir, phase: phase, momentumPhase: momentumPhase)
            testScroll.applyScrollInput(delta: -60, phase: .began, momentumPhase: [])
            // zk:allow(inverted-scroll-delta): intentional custom flip
            customScroll.applyScrollInput(delta: -deltaY, phase: phase, momentumPhase: momentumPhase)
            // zk:allow(inverted-scroll-delta): intentional multiline flip
            shelfScroll.applyScrollInput(
                delta: -deltaX,
                phase: phase,
                momentumPhase: momentumPhase
            )
            """,
            context: .init(relativePath: "Sources/MyApp/Feed.swift", isZeroKitRepo: false)
        )
        XCTAssertTrue(okScroll.isEmpty, "Expected zero violations for direct deltaY, unrelated calls, RTL multiplier, literals, and zk:allow, got: \(okScroll)")
    }

    // MARK: - 2. RenderScene Structural & Polarity Audit (CPU-Safe)

    func testRenderSceneAuditDetectsPolarityAndOpaqueVibrancyViolations() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device required to initialize GlyphAtlas")
        }
        let atlas = GlyphAtlas(device: device)
        let ctx = RenderContext(atlas: atlas)
        let vp = CGSize(width: 480, height: 260)

        // Case A: Light (.plusDarker) vibrant ink drawn on Dark Liquid Glass -> must flag glass-polarity-mismatch
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false)
        let card = CGRect(x: 20, y: 20, width: 220, height: 80)
        ctx.addLiquidGlass(card, radiusPt: 14, layer: .glassChrome)
        let wrongLightInk = Ink.glassPrimary(isLight: true)
        ctx.drawLabel("Broken Light Ink", in: card, style: .controlLabel, ink: wrongLightInk, alignment: .center, layer: .glassChrome)
        let badDarkScene = ctx.finishScene()
        let badDarkReport = badDarkScene.auditInvariants()
        XCTAssertFalse(badDarkReport.allPassed)
        XCTAssertTrue(
            badDarkReport.designViolations.contains(where: { $0.rule == "glass-polarity-mismatch" }),
            "Expected glass-polarity-mismatch for .plusDarker on dark glass, got: \(badDarkReport.designViolations)"
        )

        // Case B: Dark (.plusLighter) vibrant ink drawn on Light Liquid Glass -> must flag glass-polarity-mismatch
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true)
        ctx.addLiquidGlass(card, radiusPt: 14, layer: .glassChrome)
        let wrongDarkInk = Ink.glassPrimary(isLight: false)
        ctx.drawLabel("Broken Dark Ink", in: card, style: .controlLabel, ink: wrongDarkInk, alignment: .center, layer: .glassChrome)
        let badLightScene = ctx.finishScene()
        let badLightReport = badLightScene.auditInvariants()
        XCTAssertFalse(badLightReport.allPassed)
        XCTAssertTrue(
            badLightReport.designViolations.contains(where: { $0.rule == "glass-polarity-mismatch" }),
            "Expected glass-polarity-mismatch for .plusLighter on light glass, got: \(badLightReport.designViolations)"
        )

        // Case C: Vibrant ink drawn over an opaque solid fill -> must flag vibrant-ink-on-opaque
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true)
        ctx.addRect(card, radiusPt: 14, fill: SIMD4(1, 1, 1, 1), layer: .glassChrome)
        ctx.drawLabel("Opaque Bug", in: card, style: .controlLabel, ink: .glassPrimary(isLight: true), alignment: .center, layer: .glassChrome)
        let badOpaqueScene = ctx.finishScene()
        let badOpaqueReport = badOpaqueScene.auditInvariants()
        XCTAssertFalse(badOpaqueReport.allPassed)
        XCTAssertTrue(
            badOpaqueReport.designViolations.contains(where: { $0.rule == "vibrant-ink-on-opaque" }),
            "Expected vibrant-ink-on-opaque over solid fill, got: \(badOpaqueReport.designViolations)"
        )

        // Case D: Invalid slider numericRange -> structural violation
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false)
        ctx.registerHit(HitRegion(
            id: "broken_slider",
            rectPt: CGRect(x: 20, y: 20, width: 120, height: 24),
            role: .slider,
            label: "Broken Slider",
            numericValue: 0.5,
            numericRange: 1.0...1.0
        ))
        let badSliderReport = ctx.finishScene().auditInvariants()
        XCTAssertFalse(badSliderReport.allPassed)
        XCTAssertTrue(badSliderReport.violations.contains(where: { $0.contains("Invalid numericRange") }))

        // Case E: Canonical `ctx.glassInk(.primary)` + `ctx.addLiquidGlass` passes under BOTH Light, Dark, and Reduce Transparency!
        for isLight in [false, true] {
            for reduceTrans in [false, true] {
                ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, reduceTransparency: reduceTrans)
                ctx.addLiquidGlass(card, radiusPt: 14, layer: .glassChrome)
                ctx.drawLabel("Canonical Glass", in: card, style: .controlLabel, ink: ctx.glassInk(.primary), alignment: .center, layer: .glassChrome)
                let cleanReport = ctx.finishScene().auditInvariants()
                XCTAssertTrue(
                    cleanReport.allPassed,
                    "Canonical glassInk failed (light=\(isLight), reduceTransparency=\(reduceTrans)): \(cleanReport.violations)"
                )
            }
        }
    }

    // MARK: - 3. Hostile-Appearance GPU Regression Matrix

    @MainActor
    func testHostileAppearanceMatrixCanonicalControlsGPU() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("Metal GPU required for offscreen hostile-appearance pixel verification")
        }

        // Custom themes whose palette polarity deliberately INVERTS host appearance:
        let forcedLightTheme = Theme(
            id: "forced_light",
            displayName: "ForcedLight",
            darkPalette: ColorPalette.resolved(isLight: true),
            lightPalette: ColorPalette.resolved(isLight: true),
            respectsSystemAccent: false
        )
        let forcedDarkTheme = Theme(
            id: "forced_dark",
            displayName: "ForcedDark",
            darkPalette: ColorPalette.resolved(isLight: false),
            lightPalette: ColorPalette.resolved(isLight: false),
            respectsSystemAccent: false
        )

        // Verify Increase Contrast on Light host + Forced Dark theme keeps LIGHT ink (not black on dark!).
        let icDarkPal = forcedDarkTheme.resolvePalette(isLight: true, reduceTransparency: false, increaseContrast: true)
        XCTAssertFalse(icDarkPal.isLight)
        XCTAssertGreaterThan(
            Theme.contrastRatio(icDarkPal.textPrimary, icDarkPal.canvasBg),
            7.0,
            "Increase Contrast on a dark custom theme in Light host must preserve high-contrast light ink"
        )

        @MainActor
        final class CanonicalPanelController: ZeroKitPageController {
            var activeTheme: Theme = .apple
            var forceReduceTransparency: Bool = false
            var forceIncreaseContrast: Bool = false
            var customTextScale: Float = 1.0
            let sidebar = FloatingSidebar(
                items: [
                    .init(id: "general", title: "General", symbol: "gear"),
                    .init(id: "appearance", title: "Appearance", symbol: "paintbrush")
                ],
                selectedID: "general",
                expandedWidthPt: 180
            )
            var choice = ChoiceGroupBehavior(
                groupID: "seg",
                items: [
                    .init(id: "a", label: "Day"),
                    .init(id: "b", label: "Week")
                ],
                selectedID: "a"
            )
            var switchOn = true
            var sliderVal: Float = 0.6

            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }

            func buildScene(
                ctx: RenderContext,
                viewportPt: CGSize,
                scale: Float,
                isLightMode: Bool,
                hoveredID: String?,
                focusedID: String?,
                pointerPt: CGPoint?
            ) {
                ctx.theme = activeTheme
                ctx.textScale = customTextScale
                let renderBody: () -> Void = {
                    ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: ctx.palette.canvasBg, layer: .baseChrome)
                    let contentRect = self.sidebar.draw(
                        into: ctx,
                        viewportPt: viewportPt,
                        hoveredID: hoveredID,
                        focusedID: focusedID
                    )
                    let contentX = contentRect.minX + 12

                    // 1. Canonical Liquid Glass card with atomic glassInk primary & secondary labels
                    let glassCard = CGRect(x: contentX, y: 24, width: 320, height: 84)
                    ctx.addLiquidGlass(glassCard, radiusPt: 16, layer: .glassChrome)
                    ctx.drawLabel(
                        "Glass Title",
                        in: CGRect(x: glassCard.minX + 16, y: glassCard.minY + 12, width: glassCard.width - 32, height: 24),
                        style: .headline,
                        ink: ctx.glassInk(.primary),
                        alignment: .leading,
                        layer: .glassChrome
                    )
                    ctx.drawLabel(
                        "Secondary subtitle",
                        in: CGRect(x: glassCard.minX + 16, y: glassCard.minY + 42, width: glassCard.width - 32, height: 20),
                        style: .secondaryLabel,
                        ink: ctx.glassInk(.secondary),
                        alignment: .leading,
                        layer: .glassChrome
                    )

                    // 2. ButtonAtom variants including customFill (.good green) & .glass
                    let btnY: CGFloat = 126
                    ButtonAtom.draw(into: ctx, id: "btn_pri", title: "Save", variant: .primary, rectPt: CGRect(x: contentX, y: btnY, width: 76, height: 32), layer: .glassChrome)
                    ButtonAtom.draw(into: ctx, id: "btn_live", title: "Live", variant: .primary, customFill: ctx.palette.good, rectPt: CGRect(x: contentX + 86, y: btnY, width: 68, height: 32), layer: .glassChrome)
                    ButtonAtom.draw(into: ctx, id: "btn_sec", title: "Cancel", variant: .secondary, rectPt: CGRect(x: contentX + 164, y: btnY, width: 76, height: 32), layer: .glassChrome)
                    ButtonAtom.draw(into: ctx, id: "btn_glass", title: "Glass", variant: .glass, rectPt: CGRect(x: contentX + 250, y: btnY, width: 76, height: 32), layer: .glassChrome)

                    // 3. White grouped card (tests translucent Light Mode control fills vs solid white backdrop)
                    let whiteCard = CGRect(x: contentX, y: 178, width: 320, height: 112)
                    let cardFill = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 1) : ctx.palette.surface
                    ctx.addRect(whiteCard, radiusPt: 14, fill: cardFill, border: ctx.palette.border, borderWidthPt: 0.75, layer: .baseChrome)

                    let pushOnCard = CGRect(x: whiteCard.minX + 16, y: whiteCard.minY + 14, width: 108, height: 26)
                    MacOSControls.drawPushButton(
                        into: ctx,
                        id: "card_push",
                        rectPt: pushOnCard,
                        title: "Choose…",
                        layer: .baseChrome
                    )
                    ctx.recordNamedRect("card_push", rectPt: pushOnCard)
                    ctx.recordNamedRect("white_card_bg", rectPt: CGRect(x: whiteCard.maxX - 44, y: whiteCard.minY + 14, width: 28, height: 26))

                    MacOSControls.drawSwitch(
                        into: ctx,
                        id: "card_switch",
                        origin: CGPoint(x: whiteCard.minX + 144, y: whiteCard.minY + 15),
                        label: "Enabled",
                        isOn: self.switchOn,
                        layer: .baseChrome
                    )
                    ChoiceGroupAtom.draw(
                        into: ctx,
                        behavior: self.choice,
                        rectPt: CGRect(x: whiteCard.minX + 16, y: whiteCard.minY + 56, width: 160, height: 28),
                        style: .segmented,
                        layer: .baseChrome
                    )
                    MacOSControls.drawSlider(
                        into: ctx,
                        id: "card_slider",
                        rectPt: CGRect(x: whiteCard.minX + 190, y: whiteCard.minY + 58, width: 114, height: 24),
                        value: self.sliderVal,
                        layer: .baseChrome
                    )

                    ctx.recordNamedRect("glass_title", rectPt: CGRect(x: glassCard.minX + 16, y: glassCard.minY + 12, width: 140, height: 24))
                    ctx.recordNamedRect("glass_bg", rectPt: CGRect(x: glassCard.maxX - 50, y: glassCard.minY + 12, width: 34, height: 24))
                }

                if forceReduceTransparency || forceIncreaseContrast {
                    ctx.withAccessibilityOverrides(increaseContrast: forceIncreaseContrast, reduceTransparency: forceReduceTransparency, renderBody)
                } else {
                    renderBody()
                }
            }

            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                if id == "card_switch" { switchOn.toggle() }
            }
        }

        struct MatrixCase {
            let label: String
            let hostLight: Bool
            let theme: Theme
            let reduceTransparency: Bool
            let increaseContrast: Bool
            let textScale: Float
        }

        let cases: [MatrixCase] = [
            .init(label: "Apple Dark", hostLight: false, theme: .apple, reduceTransparency: false, increaseContrast: false, textScale: 1.0),
            .init(label: "Apple Light", hostLight: true, theme: .apple, reduceTransparency: false, increaseContrast: false, textScale: 1.0),
            .init(label: "Dark Host + Forced Light Theme", hostLight: false, theme: forcedLightTheme, reduceTransparency: false, increaseContrast: false, textScale: 1.0),
            .init(label: "Light Host + Forced Dark Theme", hostLight: true, theme: forcedDarkTheme, reduceTransparency: false, increaseContrast: false, textScale: 1.0),
            .init(label: "Monochrome Light", hostLight: true, theme: .monochrome, reduceTransparency: false, increaseContrast: false, textScale: 1.0),
            .init(label: "Reduce Transparency Light", hostLight: true, theme: .apple, reduceTransparency: true, increaseContrast: false, textScale: 1.0),
            .init(label: "Increase Contrast Inverted Dark", hostLight: true, theme: forcedDarkTheme, reduceTransparency: false, increaseContrast: true, textScale: 1.0),
            .init(label: "Dynamic Type 1.35x", hostLight: false, theme: .apple, reduceTransparency: false, increaseContrast: false, textScale: 1.35)
        ]

        let controller = CanonicalPanelController()
        let harness = try TestHarness(controller: controller, viewportPt: CGSize(width: 680, height: 340), scale: 2.0)

        for c in cases {
            controller.activeTheme = c.theme
            controller.forceReduceTransparency = c.reduceTransparency
            controller.forceIncreaseContrast = c.increaseContrast
            controller.customTextScale = c.textScale
            harness.canvasView.isLightMode = c.hostLight

            let snap = try harness.renderFrame()
            let report = try harness.auditInvariants()
            XCTAssertTrue(report.passed, "[\(c.label)] invariant violations: \(report.violations)")

            // Verify glass title text produces clear pixel contrast against adjacent glass background
            let titleRect = try XCTUnwrap(snap.scene.namedRectsPt["glass_title"])
            let bgRect = try XCTUnwrap(snap.scene.namedRectsPt["glass_bg"])
            let titleStats = regionLumaStats(in: snap.image, rectPt: titleRect, scale: 2.0)
            let bgStats = regionLumaStats(in: snap.image, rectPt: bgRect, scale: 2.0)
            let expectedLight = c.theme.resolvePalette(isLight: c.hostLight).isLight
            if expectedLight {
                XCTAssertLessThan(
                    titleStats.minLuma,
                    bgStats.meanLuma - 0.30,
                    "[\(c.label)] Light-polarity glass title must render clearly darker than glass backdrop (minLuma=\(titleStats.minLuma), bgMean=\(bgStats.meanLuma))"
                )
            } else {
                XCTAssertGreaterThan(
                    titleStats.maxLuma,
                    bgStats.meanLuma + 0.30,
                    "[\(c.label)] Dark-polarity glass title must render clearly brighter than glass backdrop (maxLuma=\(titleStats.maxLuma), bgMean=\(bgStats.meanLuma))"
                )
            }

            // In Apple Light on a pure white card, verify translucent push button is visibly distinct yet NOT muddy dark gray (not 227/255!)
            if c.label == "Apple Light" {
                let pushRect = try XCTUnwrap(snap.scene.namedRectsPt["card_push"])
                let cardBgRect = try XCTUnwrap(snap.scene.namedRectsPt["white_card_bg"])
                // Sample left edge of button interior (away from centered text)
                let fillSampleRect = CGRect(x: pushRect.minX + 6, y: pushRect.minY + 6, width: 10, height: 14)
                let fillLuma = regionLumaStats(in: snap.image, rectPt: fillSampleRect, scale: 2.0).meanLuma
                let cardLuma = regionLumaStats(in: snap.image, rectPt: cardBgRect, scale: 2.0).meanLuma
                XCTAssertGreaterThan(cardLuma - fillLuma, 0.03, "Light push button on white card must remain visibly distinct from #FFFFFF card")
                XCTAssertGreaterThan(fillLuma, 0.91, "Light push button on white card must use translucent fill (~0.94 luma), not muddy opaque 227/255 (~0.89)")
            }
        }
    }

    private func regionLumaStats(in image: CGImage, rectPt: CGRect, scale: CGFloat) -> (minLuma: Float, maxLuma: Float, meanLuma: Float) {
        let w = image.width
        let h = image.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let cg = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return (0, 0, 0)
        }
        cg.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let x0 = max(0, Int(floor(rectPt.minX * scale)))
        let y0 = max(0, Int(floor(rectPt.minY * scale)))
        let x1 = min(w, Int(ceil(rectPt.maxX * scale)))
        let y1 = min(h, Int(ceil(rectPt.maxY * scale)))
        var minL: Float = 1.0
        var maxL: Float = 0.0
        var sumL: Float = 0.0
        var count = 0
        for y in y0..<y1 {
            let rowOff = y * w * 4
            for x in x0..<x1 {
                let off = rowOff + x * 4
                let r = Float(rgba[off]) / 255.0
                let g = Float(rgba[off + 1]) / 255.0
                let b = Float(rgba[off + 2]) / 255.0
                let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
                minL = min(minL, l)
                maxL = max(maxL, l)
                sumL += l
                count += 1
            }
        }
        return (minL, maxL, count > 0 ? sumL / Float(count) : 0)
    }

    // MARK: - 4. PR 4 Regressions: withTheme BackdropConfig Isolation & Monochrome Secondary customFill Contrast

    @MainActor
    func testWithThemeRestoresEntireBackdropConfigAndSecondaryCustomFillContrast() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)
        ctx.theme = .apple
        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 200), scale: 2.0, isLightMode: false)
        let beforeBackdrop = ctx.backdrop

        // Entering a scoped theme with backdrop accent overrides (e.g. .graphite) must NOT leak accentA/accentB!
        ctx.withTheme(.graphite) {
            ctx.addRect(CGRect(x: 10, y: 10, width: 40, height: 40), fill: ctx.palette.accent)
            ctx.withTheme(.monochrome) {
                ctx.addRect(CGRect(x: 60, y: 10, width: 40, height: 40), fill: ctx.palette.accent)
            }
        }
        XCTAssertEqual(ctx.backdrop.baseColor, beforeBackdrop.baseColor)
        XCTAssertEqual(ctx.backdrop.accentA, beforeBackdrop.accentA, "withTheme must restore backdrop.accentA")
        XCTAssertEqual(ctx.backdrop.accentB, beforeBackdrop.accentB, "withTheme must restore backdrop.accentB")
        _ = ctx.finishScene()

        // Secondary ButtonAtom with explicit customFill == palette.accent under Theme.monochrome must render contrasting text on GPU
        for isLight in [false, true] {
            ctx.theme = .monochrome
            ctx.beginFrame(viewportPt: CGSize(width: 300, height: 100), scale: 2.0, isLightMode: isLight)
            let fill = ctx.palette.accent
            let btnRect = CGRect(x: 20, y: 20, width: 110, height: 32)
            ButtonAtom.draw(
                into: ctx,
                id: "mono_sec",
                title: "Active",
                variant: .secondary,
                customFill: fill,
                rectPt: btnRect
            )
            let scene = ctx.finishScene()
            let (img, _) = try comp.encodeOffscreen(scene: scene)
            let stats = regionLumaStats(in: img, rectPt: btnRect.insetBy(dx: 12, dy: 4), scale: 2.0)
            XCTAssertGreaterThan(
                stats.maxLuma - stats.minLuma,
                0.55,
                "Monochrome secondary customFill button (isLight=\(isLight)) must render high-contrast text (min=\(stats.minLuma), max=\(stats.maxLuma))"
            )
        }
    }
}
