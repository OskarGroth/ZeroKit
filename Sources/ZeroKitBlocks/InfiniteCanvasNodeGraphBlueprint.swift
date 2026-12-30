import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own pure-`ZeroKitCore` Blueprint #9: Infinite-Canvas Node Graph.
///
/// Combines five headless `ZeroKitCore` primitives into a 120 Hz Figma / Blender / Shader-Graph canvas:
/// - `CanvasCamera`: cursor-anchored zoom, pan, 120 Hz spring fit-to-all (`⌘0`), adaptive LOD grid, viewport culling
/// - `SelectionModel<String>`: click, `⌘`-toggle, world-space marquee lasso, `⌘A`, `⎋` cancel/clear
/// - `UndoStack<[Node]>`: coalesced node-drag undo/redo (`⌘Z` / `⇧⌘Z`)
/// - `ShortcutRouter`: declarative keyboard shortcuts + badge introspection
/// - Mode 11 Analytical GPU Cubic Bezier wires (`ctx.addCubicBezier`) + Liquid Glass node cards
public final class InfiniteCanvasNodeGraphBlueprint {
    public struct Node: Identifiable, Equatable, Sendable {
        public let id: String
        public var title: String
        public var subtitle: String
        public var positionWorldPt: CGPoint
        public var sizeWorldPt: CGSize
        public var accent: SIMD4<Float>

        public init(
            id: String,
            title: String,
            subtitle: String,
            positionWorldPt: CGPoint,
            sizeWorldPt: CGSize = CGSize(width: 196, height: 84),
            accent: SIMD4<Float> = SIMD4(0.20, 0.65, 1.0, 1.0)
        ) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.positionWorldPt = positionWorldPt
            self.sizeWorldPt = sizeWorldPt
            self.accent = accent
        }

        public var worldRect: CGRect {
            CGRect(origin: positionWorldPt, size: sizeWorldPt)
        }

        public var inputPortWorldPt: CGPoint {
            CGPoint(x: positionWorldPt.x, y: positionWorldPt.y + sizeWorldPt.height * 0.5)
        }

        public var outputPortWorldPt: CGPoint {
            CGPoint(x: positionWorldPt.x + sizeWorldPt.width, y: positionWorldPt.y + sizeWorldPt.height * 0.5)
        }
    }

    public struct Edge: Equatable, Sendable {
        public let fromNodeID: String
        public let toNodeID: String

        public init(from fromNodeID: String, to toNodeID: String) {
            self.fromNodeID = fromNodeID
            self.toNodeID = toNodeID
        }
    }

    public var camera = CanvasCamera(originWorldPt: CGPoint(x: -40, y: -40), zoom: 1.0)
    public var history: UndoStack<[Node]>
    public var edges: [Edge]
    public var selection = SelectionModel<String>()
    public let shortcuts = ShortcutRouter()

    private enum DragMode {
        case none
        case pan(lastScreenPt: CGPoint)
        case moveNodes(startWorldPt: CGPoint, initialPositions: [String: CGPoint])
        case marquee
    }

    private var dragMode: DragMode = .none
    private var lastViewportPt: CGSize = CGSize(width: 960, height: 600)
    private var lastBoundsPt: CGRect = .zero

    public var nodes: [Node] { history.current }

    private static func deduplicated(_ nodes: [Node]) -> [Node] {
        var seen = Set<String>()
        var result: [Node] = []
        result.reserveCapacity(nodes.count)
        for node in nodes {
            if seen.insert(node.id).inserted {
                result.append(node)
            } else if let idx = result.firstIndex(where: { $0.id == node.id }) {
                result[idx] = node
            }
        }
        return result
    }

    public init(
        nodes: [Node] = InfiniteCanvasNodeGraphBlueprint.sampleNodes(),
        edges: [Edge] = InfiniteCanvasNodeGraphBlueprint.sampleEdges()
    ) {
        self.history = UndoStack(initial: Self.deduplicated(nodes))
        self.edges = edges
        registerDefaultShortcuts()
    }

    public static func sampleNodes() -> [Node] {
        [
            Node(id: "src_camera", title: "Camera Feed", subtitle: "420v · Display P3", positionWorldPt: CGPoint(x: 60, y: 120), accent: SIMD4(0.20, 0.72, 1.0, 1.0)),
            Node(id: "compute_fft", title: "GPU Compute", subtitle: "ComputeKernel", positionWorldPt: CGPoint(x: 340, y: 60), accent: SIMD4(0.95, 0.42, 0.68, 1.0)),
            Node(id: "glass_sdf", title: "Liquid Glass SDF", subtitle: "6-Mip Blur Pyramid", positionWorldPt: CGPoint(x: 340, y: 210), accent: SIMD4(0.32, 0.92, 0.66, 1.0)),
            Node(id: "edr_out", title: "EDR Compositor", subtitle: ".rgba16Float · 120 Hz", positionWorldPt: CGPoint(x: 640, y: 130), accent: SIMD4(1.0, 0.74, 0.24, 1.0))
        ]
    }

    public static func sampleEdges() -> [Edge] {
        [
            Edge(from: "src_camera", to: "compute_fft"),
            Edge(from: "src_camera", to: "glass_sdf"),
            Edge(from: "compute_fft", to: "edr_out"),
            Edge(from: "glass_sdf", to: "edr_out")
        ]
    }

    private func registerDefaultShortcuts() {
        shortcuts.register(id: "graph.fitAll", title: "Fit Graph to View", category: "View", chord: .cmd("0")) { [weak self] in
            self?.fitAll(animated: true)
        }
        shortcuts.register(id: "graph.zoomIn", title: "Zoom In", category: "View", chord: .cmd("=")) { [weak self] in
            guard let self else { return }
            let center = CGPoint(x: self.lastViewportPt.width * 0.5, y: self.lastViewportPt.height * 0.5)
            self.camera.setZoom(self.camera.zoom * 1.25, aroundScreenPt: center, animated: true)
        }
        shortcuts.register(id: "graph.zoomOut", title: "Zoom Out", category: "View", chord: .cmd("-")) { [weak self] in
            guard let self else { return }
            let center = CGPoint(x: self.lastViewportPt.width * 0.5, y: self.lastViewportPt.height * 0.5)
            self.camera.setZoom(self.camera.zoom / 1.25, aroundScreenPt: center, animated: true)
        }
        shortcuts.register(id: "graph.undo", title: "Undo", category: "Edit", chord: .cmd("z")) { [weak self] in
            _ = self?.history.undo()
        }
        shortcuts.register(id: "graph.redo", title: "Redo", category: "Edit", chord: .cmdShift("z")) { [weak self] in
            _ = self?.history.redo()
        }
        shortcuts.register(id: "graph.selectAll", title: "Select All Nodes", category: "Edit", chord: .cmd("a")) { [weak self] in
            guard let self else { return }
            self.selection.selectAll(orderedIDs: self.nodes.map(\.id))
        }
        shortcuts.register(id: "graph.escape", title: "Cancel / Clear", category: "Edit", chord: .escape) { [weak self] in
            guard let self else { return }
            if self.selection.isMarqueeActive {
                self.selection.cancelMarquee()
                self.dragMode = .none
            } else {
                self.selection.clearSelection()
            }
        }
    }

    public func fitAll(animated: Bool = true) {
        var union = CGRect.null
        for n in nodes {
            union = union.isNull ? n.worldRect : union.union(n.worldRect)
        }
        guard !union.isNull else { return }
        camera.fitToWorldRect(union, viewportPt: lastViewportPt, paddingPt: 56, animated: animated)
    }

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        camera.step(dt: dt, reduceMotion: reduceMotion)
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, isEditingText: Bool = false) -> Bool {
        shortcuts.dispatch(event, activeScopes: ["global"], isEditingText: isEditingText) != nil
    }

    public func handleMagnify(factor: Float, atScreenPt pointPt: CGPoint) {
        let local = CGPoint(x: pointPt.x - lastBoundsPt.minX, y: pointPt.y - lastBoundsPt.minY)
        camera.zoom(by: factor, aroundScreenPt: local)
    }

    /// Pointer down: clicking a node selects & starts moving selected nodes;
    /// `⇧`-dragging empty canvas draws a world-space marquee lasso; plain dragging empty canvas pans the camera!
    @discardableResult
    public func handlePointerDown(at screenPt: CGPoint, modifiers: KeyModifiers = []) -> Bool {
        guard lastBoundsPt.contains(screenPt) else { return false }
        let local = CGPoint(x: screenPt.x - lastBoundsPt.minX, y: screenPt.y - lastBoundsPt.minY)
        let worldPt = camera.screenToWorld(local)
        if let hitNode = nodes.reversed().first(where: { $0.worldRect.contains(worldPt) }) {
            if !selection.isSelected(hitNode.id) || modifiers.contains(.command) || modifiers.contains(.shift) {
                selection.handleClick(id: hitNode.id, orderedIDs: nodes.map(\.id), modifiers: modifiers)
            }
            var initial: [String: CGPoint] = [:]
            for n in nodes where selection.isSelected(n.id) {
                initial[n.id] = n.positionWorldPt
            }
            dragMode = .moveNodes(startWorldPt: worldPt, initialPositions: initial)
            return true
        }
        if modifiers.contains(.shift) || modifiers.contains(.command) {
            selection.beginMarquee(at: worldPt, modifiers: modifiers)
            dragMode = .marquee
            return true
        }
        selection.clearSelection()
        dragMode = .pan(lastScreenPt: local)
        return true
    }

    public func handlePointerDrag(to screenPt: CGPoint, timestamp: Double? = nil) {
        let local = CGPoint(x: screenPt.x - lastBoundsPt.minX, y: screenPt.y - lastBoundsPt.minY)
        switch dragMode {
        case .none:
            break
        case .pan(let prev):
            camera.pan(byScreenDelta: CGPoint(x: local.x - prev.x, y: local.y - prev.y))
            dragMode = .pan(lastScreenPt: local)
        case .moveNodes(let startWorld, let initialPositions):
            let curWorld = camera.screenToWorld(local)
            let dx = curWorld.x - startWorld.x
            let dy = curWorld.y - startWorld.y
            var updated = history.current
            for i in updated.indices {
                if let orig = initialPositions[updated[i].id] {
                    updated[i].positionWorldPt = CGPoint(x: orig.x + dx, y: orig.y + dy)
                }
            }
            history.record(updated, label: "Move Nodes", coalesceKey: "graph.moveNodes", timestamp: timestamp)
        case .marquee:
            let worldPt = camera.screenToWorld(local)
            let frames = nodes.map { (id: $0.id, rectPt: $0.worldRect) }
            selection.updateMarquee(to: worldPt, itemFrames: frames)
        }
    }

    public func handlePointerUp() {
        switch dragMode {
        case .moveNodes:
            history.sealCoalescingBoundary()
        case .marquee:
            selection.endMarquee()
        default:
            break
        }
        dragMode = .none
    }

    public func draw(into ctx: RenderContext, boundsPt: CGRect, hoveredID: String?) {
        lastBoundsPt = boundsPt
        lastViewportPt = boundsPt.size
        guard boundsPt.width > 20, boundsPt.height > 20 else { return }

        ctx.addRect(boundsPt, radiusPt: 16, fill: ctx.palette.canvasBg, border: ctx.palette.border, borderWidthPt: 0.75, clipPt: boundsPt, layer: .baseChrome)

        let visWorld = camera.visibleWorldRect(viewportPt: boundsPt.size, overscanPt: 40)
        // Adaptive LOD world dot grid
        let stepW = camera.adaptiveGridStep(baseWorldStep: 32, minScreenStepPt: 22)
        let startX = floor(visWorld.minX / stepW) * stepW
        let startY = floor(visWorld.minY / stepW) * stepW
        let dotCol = ctx.palette.border
        var wx = startX
        var dotCount = 0
        while wx <= visWorld.maxX && dotCount < 900 {
            var wy = startY
            while wy <= visWorld.maxY && dotCount < 900 {
                let sp = camera.worldToScreen(CGPoint(x: wx, y: wy))
                let px = boundsPt.minX + sp.x
                let py = boundsPt.minY + sp.y
                ctx.addRect(CGRect(x: px - 1, y: py - 1, width: 2, height: 2), radiusPt: 1, fill: dotCol, clipPt: boundsPt, layer: .baseChrome)
                wy += stepW
                dotCount += 1
            }
            wx += stepW
        }

        // Mode 11 Analytical Cubic Bezier Edges (culled via padded control-point convex-hull AABB)
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let z = CGFloat(camera.zoom)
        let zoomSqrt = sqrtf(max(0.1, camera.zoom))
        // Sub-linear zoom scaling keeps wires crisp and glow tight in screen space (no bloated bloom at 400%+ zoom!)
        let strokeW = min(4.5, max(1.25, 2.15 * zoomSqrt))
        let glowR = min(2.2, max(0.75, 1.45 * zoomSqrt))
        let edgePad = CGFloat(strokeW + glowR * 2.6 + 6.0)
        for edge in edges {
            guard let a = byID[edge.fromNodeID], let b = byID[edge.toNodeID] else { continue }
            let p0Local = camera.worldToScreen(a.outputPortWorldPt)
            let p3Local = camera.worldToScreen(b.inputPortWorldPt)
            let p0 = CGPoint(x: boundsPt.minX + p0Local.x, y: boundsPt.minY + p0Local.y)
            let p3 = CGPoint(x: boundsPt.minX + p3Local.x, y: boundsPt.minY + p3Local.y)
            let ctrlOffset = max(36 * z, abs(p3.x - p0.x) * 0.45)
            let p1 = CGPoint(x: p0.x + ctrlOffset, y: p0.y)
            let p2 = CGPoint(x: p3.x - ctrlOffset, y: p3.y)
            let minX = min(min(p0.x, p1.x), min(p2.x, p3.x)) - edgePad
            let maxX = max(max(p0.x, p1.x), max(p2.x, p3.x)) + edgePad
            let minY = min(min(p0.y, p1.y), min(p2.y, p3.y)) - edgePad
            let maxY = max(max(p0.y, p1.y), max(p2.y, p3.y)) + edgePad
            let hullRect = CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
            guard hullRect.intersects(boundsPt) else { continue }
            ctx.addCubicBezier(
                from: p0,
                control1: p1,
                control2: p2,
                to: p3,
                segments: 24,
                widthPt: strokeW,
                color: a.accent,
                endColor: b.accent,
                glowRadiusPt: glowR,
                clipPt: boundsPt,
                layer: .baseChrome
            )
        }

        // Viewport-culled Liquid Glass Nodes
        for node in nodes where visWorld.intersects(node.worldRect) {
            let localRect = camera.worldToScreen(node.worldRect)
            let rect = localRect.offsetBy(dx: boundsPt.minX, dy: boundsPt.minY)
            let isSel = selection.isSelected(node.id)
            let isHover = hoveredID == node.id
            let radius = Float(max(6, 14 * z))
            let border: SIMD4<Float>? = isSel ? ctx.palette.accent : nil
            let bw: Float = isSel ? 2.0 : 0.0
            let hoverTint: SIMD4<Float>? = (!isSel && isHover)
                ? (ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.04) : SIMD4<Float>(1, 1, 1, 0.06))
                : nil
            ctx.addSoftShadow(rect, radiusPt: radius, sigmaPt: 14 * camera.zoom, offsetYPt: 6 * camera.zoom, color: SIMD4(0, 0, 0, 0.28), occluderOpaque: true, clipPt: boundsPt, layer: .glassChrome)
            ctx.addLiquidGlass(rect, radiusPt: radius, tint: hoverTint, border: border, borderWidthPt: bw, clipPt: boundsPt, layer: .glassChrome)
            if z >= 0.45 {
                let pad = 12 * z
                let gPrim = GlyphVibrancy.glassPrimary(isLightMode: ctx.palette.isLight)
                let gSec = GlyphVibrancy.glassSecondary(isLightMode: ctx.palette.isLight)
                ctx.drawText(node.title, xPt: Float(rect.minX + pad), yPt: Float(rect.minY + pad), role: .semibold, sizePt: max(9, 13 * z), color: gPrim.color, maxWidthPt: max(20, rect.width - pad * 2), clipPt: rect.intersection(boundsPt), layer: .glassChrome, vibrancy: gPrim.vibrancy)
                ctx.drawText(node.subtitle, xPt: Float(rect.minX + pad), yPt: Float(rect.minY + pad + 20 * z), role: .regular, sizePt: max(8, 10.5 * z), color: gSec.color, maxWidthPt: max(20, rect.width - pad * 2), clipPt: rect.intersection(boundsPt), layer: .glassChrome, vibrancy: gSec.vibrancy)
            }
            // Input / output port dots (sub-linear zoom cap so ports stay refined when deeply zoomed in)
            let portR = min(8.5, max(3.5, 5.0 * CGFloat(zoomSqrt)))
            let inPt = CGPoint(x: rect.minX, y: rect.midY)
            let outPt = CGPoint(x: rect.maxX, y: rect.midY)
            ctx.addRect(CGRect(x: inPt.x - portR, y: inPt.y - portR, width: portR * 2, height: portR * 2), radiusPt: Float(portR), fill: ctx.palette.surface, border: node.accent, borderWidthPt: 1.5, clipPt: boundsPt, layer: .glassChrome)
            ctx.addRect(CGRect(x: outPt.x - portR, y: outPt.y - portR, width: portR * 2, height: portR * 2), radiusPt: Float(portR), fill: node.accent, clipPt: boundsPt, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: node.id, rectPt: rect, clipRectPt: boundsPt, zOrder: 30, role: .card, label: node.title, value: isSel ? "selected" : "", isSelected: isSel))
        }

        // World-space Marquee Lasso
        if let mWorld = selection.marqueeRectPt {
            let mScreen = camera.worldToScreen(mWorld).offsetBy(dx: boundsPt.minX, dy: boundsPt.minY)
            if mScreen.width > 1 || mScreen.height > 1 {
                let ac = ctx.palette.accent
                ctx.addRect(mScreen, radiusPt: 4, fill: SIMD4(ac.x, ac.y, ac.z, 0.16), border: SIMD4(ac.x, ac.y, ac.z, 0.88), borderWidthPt: 1.25, clipPt: boundsPt, layer: .overlay)
            }
        }
    }
}
