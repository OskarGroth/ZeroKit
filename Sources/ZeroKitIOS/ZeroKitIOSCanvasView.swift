#if os(iOS)
import CoreGraphics
import Foundation
import Metal
import QuartzCore
import SwiftUI
import UIKit
import ZeroKitCore

/// Thin iOS controller protocol paired with `ZeroKitIOSCanvasView` (1 UIView, 0 UIKit widgets).
@MainActor
public protocol ZeroKitIOSPageController: AnyObject {
    func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool
    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        safeArea: UIEdgeInsets,
        scale: Float,
        isLightMode: Bool,
        activeTouchPt: CGPoint?,
        pressedID: String?
    )
    func handleTap(id: String, pointPt: CGPoint)
    func handleTouchBegan(pointPt: CGPoint, time: CFTimeInterval) -> Bool
    func handleTouchMoved(pointPt: CGPoint, time: CFTimeInterval)
    func handleTouchEnded(pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool)
    func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool
    func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval)
    func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool)
}

public extension ZeroKitIOSPageController {
    func handleTouchBegan(pointPt: CGPoint, time: CFTimeInterval) -> Bool { false }
    func handleTouchMoved(pointPt: CGPoint, time: CFTimeInterval) {}
    func handleTouchEnded(pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {}
    func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
        handleTouchBegan(pointPt: pointPt, time: time)
    }
    func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
        handleTouchMoved(pointPt: pointPt, time: time)
    }
    func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
        handleTouchEnded(pointPt: pointPt, time: time, cancelled: cancelled)
    }
}

/// Native iOS SF Symbol rasterizer bridging UIKit's SF Symbol vector engine into `GlyphAtlas`.
public enum IOSSymbolRasterizer {
    public static func rasterizer(_ name: String, _ pointSize: CGFloat, _ role: FontRole, _ scale: CGFloat) -> CGImage? {
        let weight: UIImage.SymbolWeight = switch role {
        case .medium, .serifMedium, .monoMedium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .regular, .italic, .mono: .regular
        }
        let cfg = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight, scale: .medium)
        guard let sym = UIImage(systemName: name, withConfiguration: cfg) else { return nil }
        let sz = sym.size
        guard sz.width > 0 && sz.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1.0, scale)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: sz, format: format)
        let img = renderer.image { _ in
            UIColor.white.set()
            sym.withRenderingMode(.alwaysTemplate).draw(in: CGRect(origin: .zero, size: sz))
        }
        return img.cgImage
    }
}

/// Single `UIView` Metal host for iOS / iPadOS (120 Hz ProMotion `CADisplayLink`, true 0 Hz idle,
/// Display P3 `CAMetalLayer`, direct touch routing, and lazy `UIAccessibilityElement` projection).
@MainActor
public final class ZeroKitIOSCanvasView: UIView {
    public override class var layerClass: AnyClass { CAMetalLayer.self }
    public var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    public let compositor: Compositor
    public let renderContext: RenderContext
    public weak var controller: ZeroKitIOSPageController?

    public var onAppearanceDidChange: ((Bool) -> Void)?
    public var isLightMode: Bool = false {
        didSet {
            if oldValue != isLightMode {
                onAppearanceDidChange?(isLightMode)
                requestRender(immediateWake: true)
            }
        }
    }
    public var followSystemAppearance: Bool = true
    public private(set) var lastScene: RenderScene?
    public private(set) var lastMetrics: PerfMetrics = PerfMetrics()
    public private(set) var currentFPS: Double = 0
    public private(set) var isIdleSuspended: Bool = false
    private var recentFrameTimestamps: [CFTimeInterval] = []

    private var displayLink: CADisplayLink?
    private var isDirty: Bool = true
    private var isRenderingFrame: Bool = false
    private var lastTickTime: CFTimeInterval = 0
    private var lastPhysicsStepTime: CFTimeInterval = 0
    private var lastActivityTime: CFTimeInterval = CACurrentMediaTime()
    private var startTime: CFTimeInterval = CACurrentMediaTime()
    private var idleReclaimWorkItem: DispatchWorkItem?

    private struct TrackedTouch {
        var downPt: CGPoint
        var currentPt: CGPoint
        var pressedID: String?
        var claimed: Bool
    }
    private var trackedTouches: [ObjectIdentifier: TrackedTouch] = [:]
    private var primaryTouchID: ObjectIdentifier?
    private var activeTouchPt: CGPoint?
    private var pressedHitID: String?
    private var cachedAXElements: [UIAccessibilityElement]?
    private var cachedAXGeneration: UInt64 = 0
    private var sceneGeneration: UInt64 = 0

    public init(frame: CGRect = .zero, device: MTLDevice? = nil) throws {
        guard let dev = device ?? MTLCreateSystemDefaultDevice() else {
            throw CompositorError.failedToCreateCommandQueue
        }
        let comp = try Compositor(device: dev, symbolRasterizer: IOSSymbolRasterizer.rasterizer)
        self.compositor = comp
        self.renderContext = RenderContext(atlas: comp.atlas)
        super.init(frame: frame)

        isOpaque = true
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = false

        metalLayer.device = dev
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        metalLayer.framebufferOnly = false
        metalLayer.maximumDrawableCount = 3
        metalLayer.isOpaque = true

        syncAppearanceFromTraitCollection()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: ZeroKitIOSCanvasView, _) in
            self.syncAppearanceFromTraitCollection()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    deinit {
        displayLink?.invalidate()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopDisplayLink()
            compositor.enterIdleMemoryReclaim()
        } else {
            syncAppearanceFromTraitCollection()
            setupDisplayLinkIfNeeded()
            requestRender(immediateWake: true)
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        requestRender(immediateWake: true)
    }

    public override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        requestRender(immediateWake: true)
    }

    private func syncAppearanceFromTraitCollection() {
        guard followSystemAppearance else { return }
        let light = (traitCollection.userInterfaceStyle == .light)
        if light != isLightMode {
            isLightMode = light
        }
    }

    private func currentScale() -> Float {
        Float(max(1.0, window?.screen.scale ?? UIScreen.main.scale))
    }

    private func syncLayerGeometry() -> (scale: Float, pxW: Int, pxH: Int) {
        let scale = currentScale()
        contentScaleFactor = CGFloat(scale)
        metalLayer.contentsScale = CGFloat(scale)
        let pxW = max(2, Int((bounds.width * CGFloat(scale)).rounded()))
        let pxH = max(2, Int((bounds.height * CGFloat(scale)).rounded()))
        let targetSize = CGSize(width: pxW, height: pxH)
        if metalLayer.drawableSize != targetSize {
            metalLayer.drawableSize = targetSize
        }
        return (scale, pxW, pxH)
    }

    private static func preferredDisplayLinkRange() -> CAFrameRateRange {
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            return CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        return CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    }

    private func setupDisplayLinkIfNeeded() {
        guard displayLink == nil, window != nil else { return }
        let dl = CADisplayLink(target: self, selector: #selector(onDisplayLink(_:)))
        dl.preferredFrameRateRange = Self.preferredDisplayLinkRange()
        dl.add(to: .main, forMode: .common)
        self.displayLink = dl
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    public func requestRender(immediateWake: Bool = false) {
        let wasIdle = isIdleSuspended
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        isDirty = true
        isIdleSuspended = false
        lastActivityTime = CACurrentMediaTime()
        setupDisplayLinkIfNeeded()
        if let dl = displayLink, dl.isPaused {
            let now = CACurrentMediaTime()
            lastTickTime = now
            lastPhysicsStepTime = now
            compositor.timingRing.resetPresentedBaseline()
            dl.preferredFrameRateRange = Self.preferredDisplayLinkRange()
            dl.isPaused = false
        }
        if immediateWake && wasIdle && window != nil && !isRenderingFrame && bounds.width > 1 && bounds.height > 1 {
            let geom = syncLayerGeometry()
            isDirty = false
            _ = renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale)
        }
    }

    @objc private func onDisplayLink(_ link: CADisplayLink) {
        guard bounds.width > 1, bounds.height > 1, !isRenderingFrame else { return }
        let now = CACurrentMediaTime()
        let dt = lastTickTime > 0 ? Float(max(1.0 / 240.0, min(1.0 / 20.0, now - lastTickTime))) : (1.0 / 120.0)
        lastTickTime = now

        let physDt = lastPhysicsStepTime > 0 ? Float(max(1.0 / 240.0, min(1.0 / 20.0, now - lastPhysicsStepTime))) : dt
        lastPhysicsStepTime = now

        let ctrlAnimating = controller?.step(dt: physDt, viewportPt: bounds.size, safeArea: safeAreaInsets, now: now) ?? false
        let needsFrame = isDirty || ctrlAnimating || (lastScene?.isAnimating ?? false)

        if !needsFrame {
            if (now - lastActivityTime) >= 0.45 {
                link.isPaused = true
                isIdleSuspended = true
                currentFPS = 0
                recentFrameTimestamps.removeAll(keepingCapacity: true)
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.isIdleSuspended else { return }
                    self.compositor.enterIdleMemoryReclaim()
                }
                idleReclaimWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
            }
            return
        }

        let geom = syncLayerGeometry()
        isDirty = false
        _ = renderSingleFrame(dt: physDt, scale: geom.scale)
        if ctrlAnimating || (lastScene?.isAnimating ?? false) {
            lastActivityTime = now
        }
    }

    @discardableResult
    private func renderSingleFrame(dt: Float, scale: Float) -> Bool {
        guard !isRenderingFrame, bounds.width > 1, bounds.height > 1 else { return false }
        isRenderingFrame = true
        defer { isRenderingFrame = false }

        let now = CACurrentMediaTime()
        let time = Float(now - startTime)
        compositor.atlas.beginFrame()
        renderContext.beginFrame(viewportPt: bounds.size, scale: scale, isLightMode: isLightMode, time: time)
        controller?.buildScene(
            ctx: renderContext,
            viewportPt: bounds.size,
            safeArea: safeAreaInsets,
            scale: scale,
            isLightMode: isLightMode,
            activeTouchPt: activeTouchPt,
            pressedID: pressedHitID
        )
        let scene = renderContext.finishScene()
        lastScene = scene
        sceneGeneration &+= 1
        cachedAXElements = nil

        let tWait0 = CACurrentMediaTime()
        guard let drawable = metalLayer.nextDrawable() else { return false }
        let waitMs = (CACurrentMediaTime() - tWait0) * 1000.0
        let expectedVsyncMs = 1000.0 / Double(max(60, window?.screen.maximumFramesPerSecond ?? 120))
        let metrics = compositor.encode(
            scene: scene,
            drawable: drawable,
            presentsWithTransaction: false,
            drawableWaitMs: waitMs,
            expectedVsyncMs: expectedVsyncMs
        )
        lastMetrics = metrics
        if metrics.wasSubmitted {
            let tNow = CACurrentMediaTime()
            recentFrameTimestamps.append(tNow)
            let cutoff = tNow - 0.5
            while let first = recentFrameTimestamps.first, first < cutoff {
                recentFrameTimestamps.removeFirst()
            }
            if recentFrameTimestamps.count >= 2,
               let first = recentFrameTimestamps.first,
               let last = recentFrameTimestamps.last,
               last > first {
                currentFPS = Double(recentFrameTimestamps.count - 1) / (last - first)
            }
        }
        return metrics.wasSubmitted
    }

    // MARK: - Direct Single-UIView Simultaneous Multi-Touch Routing

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let tid = ObjectIdentifier(touch)
            let pt = touch.location(in: self)
            let hit = lastScene?.hitTest(pointPt: pt)
            let claimed = controller?.handleTouchBegan(id: tid, pointPt: pt, time: touch.timestamp) ?? false
            trackedTouches[tid] = TrackedTouch(downPt: pt, currentPt: pt, pressedID: hit?.id, claimed: claimed)
            if primaryTouchID == nil {
                primaryTouchID = tid
                activeTouchPt = pt
                pressedHitID = hit?.id
            }
        }
        requestRender(immediateWake: true)
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let tid = ObjectIdentifier(touch)
            guard var tr = trackedTouches[tid] else { continue }
            let pt = touch.location(in: self)
            tr.currentPt = pt
            if hypot(pt.x - tr.downPt.x, pt.y - tr.downPt.y) > 8 {
                tr.pressedID = nil
            }
            trackedTouches[tid] = tr
            if tid == primaryTouchID {
                activeTouchPt = pt
                pressedHitID = tr.pressedID
            }
            if tr.claimed {
                controller?.handleTouchMoved(id: tid, pointPt: pt, time: touch.timestamp)
            }
        }
        requestRender(immediateWake: true)
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let tid = ObjectIdentifier(touch)
            guard let tr = trackedTouches.removeValue(forKey: tid) else { continue }
            let pt = touch.location(in: self)
            let wasTap = hypot(pt.x - tr.downPt.x, pt.y - tr.downPt.y) <= 10
            if tr.claimed {
                controller?.handleTouchEnded(id: tid, pointPt: pt, time: touch.timestamp, cancelled: false)
            }
            if wasTap, let id = tr.pressedID ?? lastScene?.hitTest(pointPt: pt)?.id {
                controller?.handleTap(id: id, pointPt: pt)
            }
            if tid == primaryTouchID {
                primaryTouchID = trackedTouches.keys.first
                activeTouchPt = primaryTouchID.flatMap { trackedTouches[$0]?.currentPt }
                pressedHitID = primaryTouchID.flatMap { trackedTouches[$0]?.pressedID }
            }
        }
        requestRender(immediateWake: true)
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let tid = ObjectIdentifier(touch)
            guard let tr = trackedTouches.removeValue(forKey: tid) else { continue }
            let pt = touch.location(in: self)
            if tr.claimed {
                controller?.handleTouchEnded(id: tid, pointPt: pt, time: touch.timestamp, cancelled: true)
            }
            if tid == primaryTouchID {
                primaryTouchID = trackedTouches.keys.first
                activeTouchPt = primaryTouchID.flatMap { trackedTouches[$0]?.currentPt }
                pressedHitID = primaryTouchID.flatMap { trackedTouches[$0]?.pressedID }
            }
        }
        requestRender(immediateWake: true)
    }

    // MARK: - Lazy iOS VoiceOver Accessibility Projection (1 UIView -> Full Semantic Tree)

    public override var accessibilityElements: [Any]? {
        get {
            guard let scene = lastScene else { return [] }
            if let cached = cachedAXElements, cachedAXGeneration == sceneGeneration {
                return cached
            }
            var built: [UIAccessibilityElement] = []
            built.reserveCapacity(scene.hitRegions.count)
            for region in scene.hitRegions where region.isEnabled {
                let el = UIAccessibilityElement(accessibilityContainer: self)
                el.accessibilityIdentifier = region.id
                el.accessibilityLabel = region.label
                el.accessibilityValue = region.value
                el.accessibilityFrameInContainerSpace = region.rectPt
                switch region.role {
                case .button, .tab, .toggle, .popUpButton: el.accessibilityTraits = region.isSelected ? [.button, .selected] : [.button]
                case .slider: el.accessibilityTraits = [.adjustable]
                case .link: el.accessibilityTraits = [.link]
                case .image: el.accessibilityTraits = [.image]
                case .progressIndicator: el.accessibilityTraits = [.updatesFrequently]
                case .heading: el.accessibilityTraits = [.header]
                case .staticText: el.accessibilityTraits = [.staticText]
                default: el.accessibilityTraits = []
                }
                built.append(el)
            }
            cachedAXElements = built
            cachedAXGeneration = sceneGeneration
            return built
        }
        set {}
    }
}

/// Drop-in SwiftUI bridge for embedding a `ZeroKitIOSCanvasView` selectively inside an existing iOS app.
public struct ZeroKitIOSCanvasRepresentable: UIViewRepresentable {
    public let controller: ZeroKitIOSPageController
    public var isLightMode: Bool?

    public init(controller: ZeroKitIOSPageController, isLightMode: Bool? = nil) {
        self.controller = controller
        self.isLightMode = isLightMode
    }

    public func makeUIView(context: Context) -> ZeroKitIOSCanvasView {
        let view = try! ZeroKitIOSCanvasView(frame: .zero)
        view.controller = controller
        if let light = isLightMode {
            view.followSystemAppearance = false
            view.isLightMode = light
        }
        return view
    }

    public func updateUIView(_ uiView: ZeroKitIOSCanvasView, context: Context) {
        uiView.controller = controller
        if let light = isLightMode {
            uiView.followSystemAppearance = false
            uiView.isLightMode = light
        }
        uiView.requestRender()
    }
}
#endif
