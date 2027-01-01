#if os(macOS)
import Foundation
import Metal
import XCTest
@testable import ZeroKitCore
@testable import ZeroKitMac

@MainActor
private final class DriverTestController: ZeroKitPageController {
    var scrollOffset: Float = 0
    var clickedIDs: [String] = []
    var lastHoveredID: String?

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
        ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: SIMD4<Float>(0.10, 0.14, 0.22, 1.0))
        let btnRect = CGRect(x: 40, y: 40 + CGFloat(scrollOffset), width: 180, height: 48)
        let isHovered = (hoveredID == "apply-btn")
        ctx.addRect(
            btnRect,
            radiusPt: 12,
            fill: isHovered ? SIMD4<Float>(0.25, 0.58, 1.0, 1.0) : SIMD4<Float>(0.18, 0.42, 0.85, 1.0)
        )
        ctx.registerHit(HitRegion(
            id: "apply-btn",
            actionID: "apply-btn",
            rectPt: btnRect,
            role: .button,
            label: "Apply"
        ))
    }

    func handleHover(id: String?, pointerPt: CGPoint?) {
        lastHoveredID = id
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        clickedIDs.append(id)
        ZeroKitHeadlessDriver.emitCurrentEvent("applied", payload: ["target": id])
    }

    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
        scrollOffset += deltaY
    }
}

@MainActor
final class ZeroKitHeadlessDriverTests: XCTestCase {
    func testHeadlessDriverRendersIntoMTLTextureAndUMABuffer() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }
        let sizePt = CGSize(width: 480, height: 320)
        let canvas = try ZeroKitCanvasView(frame: NSRect(origin: .zero, size: sizePt), device: device)
        let ctrl = DriverTestController()
        canvas.controller = ctrl

        let driver = ZeroKitHeadlessDriver(canvas: canvas, sizePt: sizePt, scale: 2.0, isLightMode: false)
        let pxW = 960
        let pxH = 640
        let bpr = ((pxW * 4 + 255) / 256) * 256
        let sharedBuf = try XCTUnwrap(device.makeBuffer(length: bpr * pxH, options: .storageModeShared))

        let first = try XCTUnwrap(driver.stepAndRender(
            dt: 1.0 / 24.0,
            destinationBuffer: sharedBuf,
            destinationBytesPerRow: bpr
        ))
        XCTAssertEqual(first.texture.width, pxW)
        XCTAssertEqual(first.texture.height, pxH)
        XCTAssertEqual(first.state.frameIndex, 0)

        // Verify UMA buffer received real non-zero rendered BGRA pixels (clear color + blue button).
        let bytes = sharedBuf.contents().assumingMemoryBound(to: UInt8.self)
        let btnPixelOffset = (64 * 2) * bpr + (100 * 2) * 4
        let b = bytes[btnPixelOffset]
        let r = bytes[btnPixelOffset + 2]
        let a = bytes[btnPixelOffset + 3]
        XCTAssertEqual(a, 255)
        XCTAssertGreaterThan(Int(b), Int(r), "Button pixel should be distinctly blue")
        XCTAssertGreaterThan(Int(b), 120, "Button pixel should be non-black")

        // Verify semantic region targeting, hover, click, and scroll dispatch.
        let target = try XCTUnwrap(driver.resolveRegionCenter(id: "apply-btn"))
        XCTAssertEqual(driver.setPointer(target.point), "apply-btn")
        XCTAssertEqual(ctrl.lastHoveredID, "apply-btn")

        driver.emitEvent("customPing", payload: ["k": "v"])
        let clicked = driver.click(at: target.point)
        XCTAssertEqual(clicked, "apply-btn")
        XCTAssertEqual(ctrl.clickedIDs, ["apply-btn"])

        driver.scroll(dy: 30, phase: .changed, momentumPhase: [], isPrecise: true)
        XCTAssertEqual(ctrl.scrollOffset, 30, accuracy: 0.01)

        let second = try XCTUnwrap(driver.stepAndRender(
            dt: 1.0 / 24.0,
            destinationBuffer: sharedBuf,
            destinationBytesPerRow: bpr
        ))
        XCTAssertEqual(second.state.frameIndex, 1)
        XCTAssertEqual(second.state.cursorKind, "pointingHand")
        XCTAssertEqual(second.state.events.first?["event"], "customPing")
    }
}
#endif
