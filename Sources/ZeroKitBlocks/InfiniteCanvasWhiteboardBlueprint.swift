import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUI
import simd

/// Copy-and-own pure-`ZeroKitCore` Blueprint #10: tldraw-Style Infinite Canvas Whiteboard.
///
/// Built from ZeroKit's headless `ZeroKitCore` primitives with zero AppKit/UIKit/SwiftUI dependencies:
/// - `CanvasCamera`: infinite 2D world, adaptive LOD dot grid, cursor-anchored zoom, 2D pan + inertia, 120 Hz Fit All
/// - `SelectionModel<String>`: click, `⇧`-multi-select, world-space marquee lasso, 8-handle live resize
/// - `UndoStack<BoardState>`: coalesced drag/resize/draw undo & redo (`⌘Z` / `⇧⌘Z`)
/// - `ShortcutRouter`: single-key tool switches (`V H R O N A P`) + editing shortcuts (`⌘D ⌫ ⌘A ⌘0 ⌘= ⌘-`)
/// - Mode 11 Analytical GPU Vectors: live bound Cubic Bezier arrows with arrowheads + smooth freehand ink polylines
/// - Inline double-click text editing via `TextEditorState` + floating Liquid Glass tool dock & style inspector
public final class InfiniteCanvasWhiteboardBlueprint {
    public enum Tool: String, CaseIterable, Sendable {
        case select
        case hand
        case rectangle
        case ellipse
        case stickyNote
        case arrow
        case draw

        public var title: String {
            switch self {
            case .select: return "Select"
            case .hand: return "Hand"
            case .rectangle: return "Rect"
            case .ellipse: return "Ellipse"
            case .stickyNote: return "Note"
            case .arrow: return "Arrow"
            case .draw: return "Draw"
            }
        }

        public var symbol: String {
            switch self {
            case .select: return "cursorarrow"
            case .hand: return "hand.raised"
            case .rectangle: return "rectangle"
            case .ellipse: return "circle"
            case .stickyNote: return "note.text"
            case .arrow: return "arrow.up.right"
            case .draw: return "scribble.variable"
            }
        }

        public var shortcutKey: String {
            switch self {
            case .select: return "V"
            case .hand: return "H"
            case .rectangle: return "R"
            case .ellipse: return "O"
            case .stickyNote: return "N"
            case .arrow: return "A"
            case .draw: return "P"
            }
        }
    }

    public enum ShapeKind: String, Codable, Sendable, Equatable {
        case rectangle
        case ellipse
        case stickyNote
        case frame
    }

    public enum FillStyle: Int, CaseIterable, Codable, Sendable, Equatable {
        case glass = 0
        case solid = 1
        case outline = 2

        public var label: String {
            switch self {
            case .glass: return "Glass"
            case .solid: return "Solid"
            case .outline: return "Line"
            }
        }
    }

    public enum ResizeHandle: String, CaseIterable, Sendable {
        case nw, n, ne, e, se, s, sw, w
    }

    public struct Shape: Identifiable, Codable, Equatable, Sendable {
        public let id: String
        public var kind: ShapeKind
        public var frameWorldPt: CGRect
        public var colorIndex: Int
        public var fillStyle: FillStyle
        public var text: String

        public init(
            id: String,
            kind: ShapeKind,
            frameWorldPt: CGRect,
            colorIndex: Int = 0,
            fillStyle: FillStyle = .glass,
            text: String = ""
        ) {
            self.id = id
            self.kind = kind
            self.frameWorldPt = frameWorldPt.standardized
            self.colorIndex = colorIndex
            self.fillStyle = fillStyle
            self.text = text
        }
    }

    public struct Arrow: Identifiable, Codable, Equatable, Sendable {
        public let id: String
        public var fromWorldPt: CGPoint
        public var toWorldPt: CGPoint
        public var fromShapeID: String?
        public var toShapeID: String?
        public var colorIndex: Int
        public var dashed: Bool

        public init(
            id: String,
            fromWorldPt: CGPoint,
            toWorldPt: CGPoint,
            fromShapeID: String? = nil,
            toShapeID: String? = nil,
            colorIndex: Int = 0,
            dashed: Bool = false
        ) {
            self.id = id
            self.fromWorldPt = fromWorldPt
            self.toWorldPt = toWorldPt
            self.fromShapeID = fromShapeID
            self.toShapeID = toShapeID
            self.colorIndex = colorIndex
            self.dashed = dashed
        }
    }

    public struct Stroke: Identifiable, Codable, Equatable, Sendable {
        public let id: String
        public var pointsWorldPt: [CGPoint]
        public var colorIndex: Int
        public var widthWorldPt: Float

        public init(id: String, pointsWorldPt: [CGPoint], colorIndex: Int = 1, widthWorldPt: Float = 3.0) {
            self.id = id
            self.pointsWorldPt = pointsWorldPt
            self.colorIndex = colorIndex
            self.widthWorldPt = widthWorldPt
        }

        public var worldBounds: CGRect {
            guard let first = pointsWorldPt.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in pointsWorldPt.dropFirst() {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            let pad = CGFloat(max(4, widthWorldPt * 2))
            return CGRect(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
        }
    }

    public struct BoardState: Codable, Equatable, Sendable {
        public var shapes: [Shape]
        public var arrows: [Arrow]
        public var strokes: [Stroke]

        public init(shapes: [Shape], arrows: [Arrow], strokes: [Stroke]) {
            self.shapes = shapes
            self.arrows = arrows
            self.strokes = strokes
        }

        public var allItemIDs: [String] {
            shapes.map(\.id) + arrows.map(\.id) + strokes.map(\.id)
        }
    }

    /// 6 curated accent colors tuned for both dark & light Apple surfaces.
    public static let swatches: [(name: String, color: SIMD4<Float>, stickyDark: SIMD4<Float>, stickyLight: SIMD4<Float>)] = [
        ("Sky",      SIMD4(0.24, 0.62, 1.00, 1.0), SIMD4(0.14, 0.25, 0.38, 0.94), SIMD4(0.84, 0.93, 1.00, 0.97)),
        ("Coral",    SIMD4(0.98, 0.38, 0.45, 1.0), SIMD4(0.38, 0.16, 0.20, 0.94), SIMD4(1.00, 0.87, 0.89, 0.97)),
        ("Mint",     SIMD4(0.20, 0.84, 0.56, 1.0), SIMD4(0.13, 0.31, 0.23, 0.94), SIMD4(0.84, 0.98, 0.90, 0.97)),
        ("Amber",    SIMD4(1.00, 0.72, 0.20, 1.0), SIMD4(0.38, 0.29, 0.11, 0.94), SIMD4(1.00, 0.94, 0.74, 0.97)),
        ("Violet",   SIMD4(0.64, 0.45, 1.00, 1.0), SIMD4(0.26, 0.18, 0.39, 0.94), SIMD4(0.92, 0.88, 1.00, 0.97)),
        ("Graphite", SIMD4(0.56, 0.60, 0.66, 1.0), SIMD4(0.22, 0.24, 0.28, 0.94), SIMD4(0.92, 0.93, 0.95, 0.97))
    ]

    public var camera = CanvasCamera(originWorldPt: CGPoint(x: -110, y: -70), zoom: 1.0, minZoom: 0.12, maxZoom: 6.0)
    public var history: UndoStack<BoardState>
    public var selection = SelectionModel<String>()
    public let shortcuts = ShortcutRouter()

    public var activeTool: Tool = .select
    public var activeColorIndex: Int = 0
    public var activeFillStyle: FillStyle = .glass
    public var dashedArrows: Bool = false
    public var snapEnabled: Bool = true
    /// User toggle for the live GPU compute backdrop.
    public var gpuBackdropEnabled: Bool = false
    /// Set by the host when its GPU compute backdrop is actually compiled and ready to draw.
    public var gpuBackdropReady: Bool = true
    public var showMinimap: Bool = true
    public var horizontalScrollZoneID: String = "whiteboard_hscroll"
    public private(set) var activeSnapGuides: [SnapEngine.Guide] = []

    /// Inline double-click text editing state (pure ZeroKitCore `TextEditorState`).
    public var editingShapeID: String? = nil
    public var textEditor = TextEditorState(text: "")
    public private(set) var editingTextRectPt: CGRect? = nil
    public private(set) var lastEditingLayout: TextEditorLayout? = nil
    private var lastAtlas: GlyphAtlas? = nil

    public private(set) var lastVisibleCount: Int = 0
    public private(set) var lastTotalCount: Int = 0
    public private(set) var activeHoverHandle: ResizeHandle? = nil
    public private(set) var isPanningOrDragging: Bool = false

    private enum DragMode {
        case none
        case pan(lastScreenPt: CGPoint, lastTime: Double, velScreen: SIMD2<Float>)
        case minimap
        case moveSelection(startWorldPt: CGPoint, baseState: BoardState)
        case resizeShape(shapeID: String, handle: ResizeHandle, startWorldPt: CGPoint, initialFrame: CGRect)
        case marquee
        case createShape(kind: ShapeKind, startWorldPt: CGPoint)
        case createArrow(startWorldPt: CGPoint, fromShapeID: String?)
        case drawStroke
    }

    private var dragMode: DragMode = .none
    private var provisionalShape: Shape? = nil
    private var provisionalArrow: Arrow? = nil
    private var provisionalStroke: Stroke? = nil
    private var frozenMinimapWorldBounds: CGRect? = nil
    private var lastMinimapWorldBounds: CGRect = .zero
    private var lastBoundsPt: CGRect = CGRect(x: 0, y: 0, width: 1200, height: 760)
    private var nextIDCounter: Int = 100
    private var usedIDs: Set<String> = []
    private var hasFittedInitial: Bool = false
    private var lastPointerWorldPt: CGPoint = .zero

    public var state: BoardState { history.current }

    public init(initialState: BoardState = InfiniteCanvasWhiteboardBlueprint.starterBoard()) {
        let clean = Self.sanitized(initialState)
        self.history = UndoStack(initial: clean, maxDepth: 160)
        self.usedIDs = Set(clean.allItemIDs)
        registerDefaultShortcuts()
    }

    private static let maxSafeWorldCoord: CGFloat = 1_000_000

    private static func isSafePoint(_ p: CGPoint) -> Bool {
        p.x.isFinite && p.y.isFinite && abs(p.x) <= maxSafeWorldCoord && abs(p.y) <= maxSafeWorldCoord
    }

    private static func validateAndSanitize(_ state: BoardState) -> BoardState? {
        var seen = Set<String>()
        var shapes: [Shape] = []
        for s in state.shapes {
            guard !s.id.isEmpty, seen.insert(s.id).inserted else { continue }
            guard s.frameWorldPt.origin.x.isFinite, s.frameWorldPt.origin.y.isFinite,
                  s.frameWorldPt.size.width.isFinite, s.frameWorldPt.size.height.isFinite,
                  s.frameWorldPt.size.width > 0, s.frameWorldPt.size.height > 0 else {
                return nil
            }
            let r = s.frameWorldPt.standardized
            guard isSafePoint(r.origin),
                  isSafePoint(CGPoint(x: r.maxX, y: r.maxY)),
                  r.width <= maxSafeWorldCoord, r.height <= maxSafeWorldCoord else {
                return nil
            }
            let clampedColor = max(0, min(Self.swatches.count - 1, s.colorIndex))
            shapes.append(Shape(id: s.id, kind: s.kind, frameWorldPt: r, colorIndex: clampedColor, fillStyle: s.fillStyle, text: s.text))
        }
        var arrows: [Arrow] = []
        for a in state.arrows {
            guard !a.id.isEmpty, seen.insert(a.id).inserted else { continue }
            guard isSafePoint(a.fromWorldPt), isSafePoint(a.toWorldPt) else { return nil }
            let clampedColor = max(0, min(Self.swatches.count - 1, a.colorIndex))
            arrows.append(Arrow(id: a.id, fromWorldPt: a.fromWorldPt, toWorldPt: a.toWorldPt, fromShapeID: a.fromShapeID, toShapeID: a.toShapeID, colorIndex: clampedColor, dashed: a.dashed))
        }
        var strokes: [Stroke] = []
        for st in state.strokes {
            guard !st.id.isEmpty, seen.insert(st.id).inserted else { continue }
            guard st.widthWorldPt.isFinite, st.widthWorldPt > 0, st.widthWorldPt <= 200 else { return nil }
            for p in st.pointsWorldPt where !isSafePoint(p) { return nil }
            let clampedColor = max(0, min(Self.swatches.count - 1, st.colorIndex))
            strokes.append(Stroke(id: st.id, pointsWorldPt: st.pointsWorldPt, colorIndex: clampedColor, widthWorldPt: st.widthWorldPt))
        }
        return BoardState(shapes: shapes, arrows: arrows, strokes: strokes)
    }

    private static func sanitized(_ state: BoardState) -> BoardState {
        if let valid = validateAndSanitize(state) { return valid }
        var seen = Set<String>()
        var shapes: [Shape] = []
        for s in state.shapes where !s.id.isEmpty && seen.insert(s.id).inserted {
            let r = s.frameWorldPt.standardized
            guard isSafePoint(r.origin), r.width.isFinite, r.height.isFinite, r.width > 0, r.height > 0,
                  r.width <= maxSafeWorldCoord, r.height <= maxSafeWorldCoord else { continue }
            shapes.append(Shape(id: s.id, kind: s.kind, frameWorldPt: r, colorIndex: max(0, min(Self.swatches.count - 1, s.colorIndex)), fillStyle: s.fillStyle, text: s.text))
        }
        var arrows: [Arrow] = []
        for a in state.arrows where !a.id.isEmpty && seen.insert(a.id).inserted {
            guard isSafePoint(a.fromWorldPt), isSafePoint(a.toWorldPt) else { continue }
            arrows.append(a)
        }
        var strokes: [Stroke] = []
        for st in state.strokes where !st.id.isEmpty && seen.insert(st.id).inserted {
            guard st.widthWorldPt.isFinite, st.widthWorldPt > 0, st.pointsWorldPt.allSatisfy(isSafePoint) else { continue }
            strokes.append(st)
        }
        return BoardState(shapes: shapes, arrows: arrows, strokes: strokes)
    }

    public static func starterBoard() -> BoardState {
        let shapes: [Shape] = [
            Shape(
                id: "frame_arch",
                kind: .frame,
                frameWorldPt: CGRect(x: 40, y: 36, width: 830, height: 420),
                colorIndex: 5,
                fillStyle: .outline,
                text: "ZEROKIT · INFINITE CANVAS (METAL 120 HZ)"
            ),
            Shape(
                id: "card_core",
                kind: .rectangle,
                frameWorldPt: CGRect(x: 82, y: 120, width: 214, height: 108),
                colorIndex: 0,
                fillStyle: .glass,
                text: "ZeroKitCore\nPure Metal + SDF Glass"
            ),
            Shape(
                id: "card_camera",
                kind: .rectangle,
                frameWorldPt: CGRect(x: 368, y: 94, width: 224, height: 108),
                colorIndex: 4,
                fillStyle: .glass,
                text: "CanvasCamera\nCursor Zoom · 0 Hz Idle"
            ),
            Shape(
                id: "card_vectors",
                kind: .ellipse,
                frameWorldPt: CGRect(x: 368, y: 268, width: 224, height: 112),
                colorIndex: 2,
                fillStyle: .glass,
                text: "Mode 11 Vectors\nBeziers · Ink · 1 Draw Call"
            ),
            Shape(
                id: "card_display",
                kind: .rectangle,
                frameWorldPt: CGRect(x: 660, y: 174, width: 178, height: 112),
                colorIndex: 1,
                fillStyle: .glass,
                text: "ProMotion 120 Hz\nDisplay P3 + EDR"
            ),
            Shape(
                id: "note_drag",
                kind: .stickyNote,
                frameWorldPt: CGRect(x: 84, y: 282, width: 196, height: 132),
                colorIndex: 3,
                fillStyle: .solid,
                text: "Drag any card!\nBound Bezier arrows\nfollow in real time."
            ),
            Shape(
                id: "note_tips",
                kind: .stickyNote,
                frameWorldPt: CGRect(x: 912, y: 112, width: 204, height: 152),
                colorIndex: 2,
                fillStyle: .solid,
                text: "Try tools below:\nP = Freehand ink\nA = Bound arrow\nR / O / N = Shapes\nDouble-click to edit!"
            )
        ]

        let arrows: [Arrow] = [
            Arrow(id: "arr_1", fromWorldPt: .zero, toWorldPt: .zero, fromShapeID: "card_core", toShapeID: "card_camera", colorIndex: 0),
            Arrow(id: "arr_2", fromWorldPt: .zero, toWorldPt: .zero, fromShapeID: "card_core", toShapeID: "card_vectors", colorIndex: 2),
            Arrow(id: "arr_3", fromWorldPt: .zero, toWorldPt: .zero, fromShapeID: "card_camera", toShapeID: "card_display", colorIndex: 4),
            Arrow(id: "arr_4", fromWorldPt: .zero, toWorldPt: .zero, fromShapeID: "card_vectors", toShapeID: "card_display", colorIndex: 1, dashed: true)
        ]

        // Graceful hand-drawn underline / accent sketch under the sticky note tip
        var sketchPts: [CGPoint] = []
        for i in 0...28 {
            let t = CGFloat(i) / 28.0
            let x = 924 + t * 180
            let y = 296 + sin(t * .pi * 2.4) * 9.0 + t * 4.0
            sketchPts.append(CGPoint(x: x, y: y))
        }
        let strokes: [Stroke] = [
            Stroke(id: "ink_accent", pointsWorldPt: sketchPts, colorIndex: 1, widthWorldPt: 3.5)
        ]
        return BoardState(shapes: shapes, arrows: arrows, strokes: strokes)
    }

    private func makeID(_ prefix: String) -> String {
        for id in state.allItemIDs { usedIDs.insert(id) }
        while true {
            nextIDCounter += 1
            let candidate = "\(prefix)_\(nextIDCounter)"
            if usedIDs.insert(candidate).inserted {
                return candidate
            }
        }
    }

    /// Completes or cancels any active drag/gesture before executing board-mutating commands so
    /// subsequent drag ticks can never overwrite commands like Undo, Duplicate, or Delete.
    private func finishActiveGestureIfNeeded() {
        switch dragMode {
        case .none:
            return
        case .marquee:
            selection.cancelMarquee()
        case .createShape:
            provisionalShape = nil
        case .createArrow:
            provisionalArrow = nil
        case .drawStroke:
            provisionalStroke = nil
        case .moveSelection, .resizeShape:
            history.sealCoalescingBoundary()
        case .pan, .minimap:
            break
        }
        activeSnapGuides.removeAll(keepingCapacity: true)
        frozenMinimapWorldBounds = nil
        dragMode = .none
        isPanningOrDragging = false
    }

    /// Cancels an interrupted touch/pointer gesture (e.g. iOS touch cancel or pinch takeover)
    /// without committing provisional shapes/arrows/strokes or launching pan inertia.
    public func cancelPointerGesture() {
        switch dragMode {
        case .none:
            return
        case .pan:
            camera.stopMotion()
        case .marquee:
            selection.cancelMarquee()
        case .createShape:
            provisionalShape = nil
        case .createArrow:
            provisionalArrow = nil
        case .drawStroke:
            provisionalStroke = nil
        case .moveSelection, .resizeShape:
            history.sealCoalescingBoundary()
        case .minimap:
            break
        }
        activeSnapGuides.removeAll(keepingCapacity: true)
        frozenMinimapWorldBounds = nil
        dragMode = .none
        isPanningOrDragging = false
    }

    /// Exports the current board state as deterministic pretty-printed JSON (agent-readable & restorable).
    public func exportJSON() -> String? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(state) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Imports a JSON-encoded `BoardState`, validating finite safe geometry and recording a clean undo step.
    @discardableResult
    public func importJSON(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(BoardState.self, from: data),
              let clean = Self.validateAndSanitize(decoded) else {
            return false
        }
        finishActiveGestureIfNeeded()
        commitInlineEditIfNeeded()
        for id in clean.allItemIDs { usedIDs.insert(id) }
        selection.clearSelection()
        history.record(clean, label: "Import JSON Board")
        history.sealCoalescingBoundary()
        fitAll(animated: true)
        return true
    }

    private func registerDefaultShortcuts() {
        for tool in Tool.allCases {
            shortcuts.register(
                id: "canvas.tool.\(tool.rawValue)",
                title: "\(tool.title) Tool",
                category: "Tools",
                chord: KeyChord(trigger: .character(tool.shortcutKey.lowercased()), modifiers: [])
            ) { [weak self] in
                self?.activeTool = tool
            }
        }
        shortcuts.register(id: "canvas.undo", title: "Undo", category: "Edit", chord: .cmd("z")) { [weak self] in
            self?.commitInlineEditIfNeeded()
            _ = self?.history.undo()
            self?.pruneSelection()
        }
        shortcuts.register(id: "canvas.redo", title: "Redo", category: "Edit", chord: .cmdShift("z")) { [weak self] in
            self?.commitInlineEditIfNeeded()
            _ = self?.history.redo()
            self?.pruneSelection()
        }
        shortcuts.register(id: "canvas.duplicate", title: "Duplicate Selection", category: "Edit", chord: .cmd("d")) { [weak self] in
            self?.duplicateSelection()
        }
        shortcuts.register(id: "canvas.selectAll", title: "Select All", category: "Edit", chord: .cmd("a")) { [weak self] in
            guard let self else { return }
            self.selection.selectAll(orderedIDs: self.state.allItemIDs)
        }
        shortcuts.register(id: "canvas.deleteBack", title: "Delete", category: "Edit", chord: KeyChord(trigger: .keyCode(51), modifiers: [])) { [weak self] in
            self?.deleteSelection()
        }
        shortcuts.register(id: "canvas.deleteFwd", title: "Forward Delete", category: "Edit", chord: KeyChord(trigger: .keyCode(117), modifiers: [])) { [weak self] in
            self?.deleteSelection()
        }
        shortcuts.register(id: "canvas.fitAll", title: "Fit All", category: "View", chord: .cmd("0")) { [weak self] in
            self?.fitAll(animated: true)
        }
        shortcuts.register(id: "canvas.zoomIn", title: "Zoom In", category: "View", chord: .cmd("=")) { [weak self] in
            self?.zoomByStep(1.25)
        }
        shortcuts.register(id: "canvas.zoomOut", title: "Zoom Out", category: "View", chord: .cmd("-")) { [weak self] in
            self?.zoomByStep(1.0 / 1.25)
        }
        shortcuts.register(id: "canvas.bringForward", title: "Bring Forward", category: "Arrange", chord: .cmd("]")) { [weak self] in
            self?.reorderSelection(forward: true)
        }
        shortcuts.register(id: "canvas.sendBackward", title: "Send Backward", category: "Arrange", chord: .cmd("[")) { [weak self] in
            self?.reorderSelection(forward: false)
        }
        // Arrow-key nudging (1 pt, or 10 pt with Shift)
        let nudgeSpecs: [(id: String, keyCode: UInt16, dx: CGFloat, dy: CGFloat)] = [
            ("left", 123, -1, 0), ("right", 124, 1, 0), ("down", 125, 0, 1), ("up", 126, 0, -1)
        ]
        for n in nudgeSpecs {
            shortcuts.register(id: "canvas.nudge.\(n.id)", title: "Nudge \(n.id)", category: "Edit", chord: KeyChord(trigger: .keyCode(n.keyCode), modifiers: [])) { [weak self] in
                self?.nudgeSelection(dx: n.dx, dy: n.dy)
            }
            shortcuts.register(id: "canvas.nudgeBig.\(n.id)", title: "Nudge \(n.id) 10pt", category: "Edit", chord: KeyChord(trigger: .keyCode(n.keyCode), modifiers: .shift)) { [weak self] in
                self?.nudgeSelection(dx: n.dx * 10, dy: n.dy * 10)
            }
        }
        shortcuts.register(id: "canvas.escape", title: "Cancel / Select", category: "Edit", chord: .escape) { [weak self] in
            guard let self else { return }
            if self.editingShapeID != nil {
                self.commitInlineEditIfNeeded()
            } else if self.selection.isMarqueeActive {
                self.selection.cancelMarquee()
                self.dragMode = .none
            } else if !self.selection.selectedIDs.isEmpty {
                self.selection.clearSelection()
            } else {
                self.activeTool = .select
            }
        }
    }

    // MARK: - Board Commands

    public func zoomByStep(_ factor: Float) {
        let center = CGPoint(x: lastBoundsPt.width * 0.5, y: lastBoundsPt.height * 0.5)
        camera.setZoom(camera.zoom * factor, aroundScreenPt: center, animated: true)
    }

    public func resetZoom100() {
        let center = CGPoint(x: lastBoundsPt.width * 0.5, y: lastBoundsPt.height * 0.5)
        camera.setZoom(1.0, aroundScreenPt: center, animated: true)
    }

    public func fitAll(animated: Bool = true) {
        var union = CGRect.null
        let st = state
        for s in st.shapes {
            union = union.isNull ? s.frameWorldPt : union.union(s.frameWorldPt)
        }
        for a in st.arrows {
            let (p0, p1) = resolvedArrowEndpoints(a, shapesByID: shapeLookup(st.shapes))
            let r = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: max(1, abs(p1.x - p0.x)), height: max(1, abs(p1.y - p0.y)))
            union = union.isNull ? r : union.union(r)
        }
        for k in st.strokes where !k.pointsWorldPt.isEmpty {
            union = union.isNull ? k.worldBounds : union.union(k.worldBounds)
        }
        guard !union.isNull else { return }
        camera.fitToWorldRect(union, viewportPt: lastBoundsPt.size, paddingPt: 76, animated: animated)
    }

    public func resetBoard() {
        finishActiveGestureIfNeeded()
        commitInlineEditIfNeeded()
        selection.clearSelection()
        let fresh = Self.starterBoard()
        for id in fresh.allItemIDs { usedIDs.insert(id) }
        history.record(fresh, label: "Reset Board")
        history.sealCoalescingBoundary()
        fitAll(animated: true)
    }

    /// Spawns 500 shapes + 250 connected Bezier arrows across the infinite canvas to demonstrate
    /// O(visible) viewport culling and locked 120 Hz ProMotion panning/zooming.
    public func spawnStressCity(count: Int = 500) {
        finishActiveGestureIfNeeded()
        commitInlineEditIfNeeded()
        var next = state
        let cols = 25
        let cellW: CGFloat = 240
        let cellH: CGFloat = 148
        let baseX: CGFloat = 60
        let baseY: CGFloat = 540
        var addedIDs: [String] = []
        addedIDs.reserveCapacity(count)

        for i in 0..<count {
            let col = i % cols
            let row = i / cols
            let id = makeID("city_node")
            addedIDs.append(id)
            let kind: ShapeKind = (i % 5 == 0) ? .stickyNote : ((i % 7 == 0) ? .ellipse : .rectangle)
            let fill: FillStyle = (kind == .stickyNote) ? .solid : ((i % 4 == 0) ? .outline : .glass)
            let rect = CGRect(
                x: baseX + CGFloat(col) * cellW + CGFloat((row % 2) * 18),
                y: baseY + CGFloat(row) * cellH,
                width: kind == .stickyNote ? 168 : 190,
                height: kind == .stickyNote ? 104 : 96
            )
            next.shapes.append(Shape(
                id: id,
                kind: kind,
                frameWorldPt: rect,
                colorIndex: i % Self.swatches.count,
                fillStyle: fill,
                text: "Node #\(i + 1)\n\(kind == .stickyNote ? "Sticky Note" : "Metal GPU Card")"
            ))
            if col > 0 && (i % 2 == 0), let prevID = addedIDs.dropLast().last {
                next.arrows.append(Arrow(
                    id: makeID("city_arr"),
                    fromWorldPt: .zero,
                    toWorldPt: .zero,
                    fromShapeID: prevID,
                    toShapeID: id,
                    colorIndex: i % Self.swatches.count,
                    dashed: (i % 6 == 0)
                ))
            }
        }
        history.record(next, label: "Spawn \(count) Shapes")
        history.sealCoalescingBoundary()
    }

    public func deleteSelection() {
        finishActiveGestureIfNeeded()
        commitInlineEditIfNeeded()
        guard !selection.selectedIDs.isEmpty else { return }
        let sel = selection.selectedIDs
        var next = state
        next.shapes.removeAll { sel.contains($0.id) }
        next.arrows.removeAll { sel.contains($0.id) || ($0.fromShapeID.map { sel.contains($0) } ?? false) || ($0.toShapeID.map { sel.contains($0) } ?? false) }
        next.strokes.removeAll { sel.contains($0.id) }
        selection.clearSelection()
        history.record(next, label: "Delete Selection")
        history.sealCoalescingBoundary()
    }

    public func duplicateSelection() {
        finishActiveGestureIfNeeded()
        commitInlineEditIfNeeded()
        guard !selection.selectedIDs.isEmpty else { return }
        let sel = selection.selectedIDs
        var next = state
        var idMap: [String: String] = [:]
        var newSelected: [String] = []
        let offset = CGPoint(x: 28, y: 28)

        for s in state.shapes where sel.contains(s.id) {
            let newID = makeID("shape")
            idMap[s.id] = newID
            newSelected.append(newID)
            var copy = s
            copy = Shape(
                id: newID,
                kind: s.kind,
                frameWorldPt: s.frameWorldPt.offsetBy(dx: offset.x, dy: offset.y),
                colorIndex: s.colorIndex,
                fillStyle: s.fillStyle,
                text: s.text
            )
            next.shapes.append(copy)
        }
        for a in state.arrows where sel.contains(a.id) {
            let newID = makeID("arrow")
            newSelected.append(newID)
            next.arrows.append(Arrow(
                id: newID,
                fromWorldPt: CGPoint(x: a.fromWorldPt.x + offset.x, y: a.fromWorldPt.y + offset.y),
                toWorldPt: CGPoint(x: a.toWorldPt.x + offset.x, y: a.toWorldPt.y + offset.y),
                fromShapeID: a.fromShapeID.flatMap { idMap[$0] },
                toShapeID: a.toShapeID.flatMap { idMap[$0] },
                colorIndex: a.colorIndex,
                dashed: a.dashed
            ))
        }
        for st in state.strokes where sel.contains(st.id) {
            let newID = makeID("ink")
            newSelected.append(newID)
            let shifted = st.pointsWorldPt.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) }
            next.strokes.append(Stroke(id: newID, pointsWorldPt: shifted, colorIndex: st.colorIndex, widthWorldPt: st.widthWorldPt))
        }

        history.record(next, label: "Duplicate")
        history.sealCoalescingBoundary()
        selection.clearSelection()
        for id in newSelected {
            selection.handleClick(id: id, orderedIDs: next.allItemIDs, modifiers: .command)
        }
    }

    public func setColor(_ index: Int) {
        finishActiveGestureIfNeeded()
        let clamped = max(0, min(Self.swatches.count - 1, index))
        activeColorIndex = clamped
        guard !selection.selectedIDs.isEmpty else { return }
        let sel = selection.selectedIDs
        var next = state
        var changed = false
        for i in next.shapes.indices where sel.contains(next.shapes[i].id) {
            next.shapes[i].colorIndex = clamped
            changed = true
        }
        for i in next.arrows.indices where sel.contains(next.arrows[i].id) {
            next.arrows[i].colorIndex = clamped
            changed = true
        }
        for i in next.strokes.indices where sel.contains(next.strokes[i].id) {
            next.strokes[i].colorIndex = clamped
            changed = true
        }
        if changed {
            history.record(next, label: "Change Color")
            history.sealCoalescingBoundary()
        }
    }

    public func setFillStyle(_ style: FillStyle) {
        finishActiveGestureIfNeeded()
        activeFillStyle = style
        guard !selection.selectedIDs.isEmpty else { return }
        let sel = selection.selectedIDs
        var next = state
        var changed = false
        for i in next.shapes.indices where sel.contains(next.shapes[i].id) && next.shapes[i].kind != .stickyNote {
            next.shapes[i].fillStyle = style
            changed = true
        }
        if changed {
            history.record(next, label: "Change Style")
            history.sealCoalescingBoundary()
        }
    }

    /// Nudges all selected items by `(dx, dy)` in world points (coalesced in undo history).
    public func nudgeSelection(dx: CGFloat, dy: CGFloat, timestamp: Double? = nil) {
        finishActiveGestureIfNeeded()
        guard !selection.selectedIDs.isEmpty, dx.isFinite, dy.isFinite else { return }
        let sel = selection.selectedIDs
        var next = state
        var changed = false
        for i in next.shapes.indices where sel.contains(next.shapes[i].id) {
            next.shapes[i].frameWorldPt = next.shapes[i].frameWorldPt.offsetBy(dx: dx, dy: dy)
            changed = true
        }
        for i in next.arrows.indices where sel.contains(next.arrows[i].id) {
            if next.arrows[i].fromShapeID == nil {
                next.arrows[i].fromWorldPt = CGPoint(x: next.arrows[i].fromWorldPt.x + dx, y: next.arrows[i].fromWorldPt.y + dy)
                changed = true
            }
            if next.arrows[i].toShapeID == nil {
                next.arrows[i].toWorldPt = CGPoint(x: next.arrows[i].toWorldPt.x + dx, y: next.arrows[i].toWorldPt.y + dy)
                changed = true
            }
        }
        for i in next.strokes.indices where sel.contains(next.strokes[i].id) {
            next.strokes[i].pointsWorldPt = next.strokes[i].pointsWorldPt.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            changed = true
        }
        if changed {
            let selKey = sel.sorted().joined(separator: ",")
            history.record(next, label: "Nudge", coalesceKey: "canvas.nudge.\(selKey)", timestamp: timestamp)
        }
    }

    /// Moves selected shapes to the front (`forward: true`) or back (`forward: false`) within their
    /// respective rendering stratum (frames vs. regular shapes), recording history only on effective change.
    public func reorderSelection(forward: Bool) {
        finishActiveGestureIfNeeded()
        guard !selection.selectedIDs.isEmpty else { return }
        let sel = selection.selectedIDs

        let frames = state.shapes.filter { $0.kind == .frame }
        let regular = state.shapes.filter { $0.kind != .frame }

        func partition(_ group: [Shape]) -> [Shape] {
            let picked = group.filter { sel.contains($0.id) }
            guard !picked.isEmpty, picked.count < group.count else { return group }
            let others = group.filter { !sel.contains($0.id) }
            return forward ? (others + picked) : (picked + others)
        }

        let newFrames = partition(frames)
        let newRegular = partition(regular)
        guard newFrames != frames || newRegular != regular else { return }

        var next = state
        next.shapes = newFrames + newRegular
        history.record(next, label: forward ? "Bring Forward" : "Send Backward")
        history.sealCoalescingBoundary()
    }

    private func pruneSelection() {
        let valid = Set(state.allItemIDs)
        for id in selection.selectedIDs where !valid.contains(id) {
            selection.handleClick(id: id, orderedIDs: state.allItemIDs, modifiers: .command)
        }
    }

    // MARK: - Inline Text Editing

    public func beginInlineEdit(shapeID: String) {
        finishActiveGestureIfNeeded()
        guard let shape = state.shapes.first(where: { $0.id == shapeID }) else { return }
        editingShapeID = shapeID
        textEditor = TextEditorState(text: shape.text)
        let len = textEditor.utf16Length
        textEditor.setSelection(utf16Range: len..<len, anchor: len)
    }

    public func syncInlineEditFromEditor() {
        guard let eid = editingShapeID else { return }
        var next = state
        guard let idx = next.shapes.firstIndex(where: { $0.id == eid }) else { return }
        if next.shapes[idx].text != textEditor.text {
            next.shapes[idx].text = textEditor.text
            history.record(next, label: "Edit Text", coalesceKey: "canvas.editText.\(eid)")
        }
    }

    public func commitInlineEditIfNeeded() {
        guard editingShapeID != nil else { return }
        syncInlineEditFromEditor()
        history.sealCoalescingBoundary()
        editingShapeID = nil
        editingTextRectPt = nil
        lastEditingLayout = nil
    }

    // MARK: - Input Routing (Pointer, 2D Trackpad Scroll, Pinch, Keyboard, HUD Actions)

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        camera.step(dt: dt, reduceMotion: reduceMotion)
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        if editingShapeID != nil {
            if event.keyCode == 53 { // Escape commits text edit
                commitInlineEditIfNeeded()
                return true
            }
            return false
        }
        guard shortcuts.matchingDescriptor(event, activeScopes: ["global"], isEditingText: false) != nil else {
            return false
        }
        finishActiveGestureIfNeeded()
        return shortcuts.dispatch(event, activeScopes: ["global"], isEditingText: false) != nil
    }

    public func handlePinch(magnificationDelta: Float, pointerPt: CGPoint?) {
        guard magnificationDelta.isFinite else { return }
        let factor = max(0.5, min(2.0, 1.0 + magnificationDelta))
        let screenPt = pointerPt ?? CGPoint(x: lastBoundsPt.midX, y: lastBoundsPt.midY)
        let local = CGPoint(x: screenPt.x - lastBoundsPt.minX, y: screenPt.y - lastBoundsPt.minY)
        camera.zoom(by: factor, aroundScreenPt: local)
    }

    /// Two-finger trackpad scroll pans the infinite canvas smoothly; holding `⌘` zooms smoothly around cursor!
    public func handleScroll(deltaX: Float, deltaY: Float, pointerPt: CGPoint?, isCommandHeld: Bool) {
        guard deltaX.isFinite && deltaY.isFinite else { return }
        if isCommandHeld {
            let factor = expf(-deltaY * 0.008)
            let screenPt = pointerPt ?? CGPoint(x: lastBoundsPt.midX, y: lastBoundsPt.midY)
            let local = CGPoint(x: screenPt.x - lastBoundsPt.minX, y: screenPt.y - lastBoundsPt.minY)
            camera.zoom(by: max(0.75, min(1.35, factor)), aroundScreenPt: local)
        } else {
            camera.pan(byScreenDelta: CGPoint(x: CGFloat(deltaX), y: CGFloat(deltaY)))
        }
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        finishActiveGestureIfNeeded()
        if id.hasPrefix("wb_tool_") {
            let raw = String(id.dropFirst("wb_tool_".count))
            if let tool = Tool(rawValue: raw) {
                commitInlineEditIfNeeded()
                activeTool = tool
                return true
            }
        }
        if id.hasPrefix("wb_color_") {
            if let idx = Int(id.dropFirst("wb_color_".count)) {
                setColor(idx)
                return true
            }
        }
        if id.hasPrefix("wb_fill_") {
            if let raw = Int(id.dropFirst("wb_fill_".count)), let style = FillStyle(rawValue: raw) {
                setFillStyle(style)
                return true
            }
        }
        switch id {
        case "wb_undo":
            commitInlineEditIfNeeded()
            _ = history.undo()
            pruneSelection()
            return true
        case "wb_redo":
            commitInlineEditIfNeeded()
            _ = history.redo()
            pruneSelection()
            return true
        case "wb_zoom_in":
            zoomByStep(1.25)
            return true
        case "wb_zoom_out":
            zoomByStep(1.0 / 1.25)
            return true
        case "wb_zoom_reset":
            resetZoom100()
            return true
        case "wb_fit_all":
            fitAll(animated: true)
            return true
        case "wb_stress_500":
            spawnStressCity(count: 500)
            return true
        case "wb_reset_board":
            resetBoard()
            return true
        case "wb_delete":
            deleteSelection()
            return true
        case "wb_arrow_dash":
            dashedArrows.toggle()
            return true
        case "wb_toggle_gpu":
            gpuBackdropEnabled.toggle()
            return true
        case "wb_toggle_snap":
            snapEnabled.toggle()
            return true
        default:
            return false
        }
    }

    public func handleHover(at screenPt: CGPoint?) {
        guard let screenPt, lastBoundsPt.contains(screenPt) else {
            activeHoverHandle = nil
            return
        }
        let local = CGPoint(x: screenPt.x - lastBoundsPt.minX, y: screenPt.y - lastBoundsPt.minY)
        lastPointerWorldPt = camera.screenToWorld(local)
        if activeTool == .select, let singleShape = singleSelectedShape() {
            activeHoverHandle = hitResizeHandle(screenPt: screenPt, shape: singleShape)
        } else {
            activeHoverHandle = nil
        }
    }

    @discardableResult
    public func handlePointerDown(
        at screenPt: CGPoint,
        clickCount: Int = 1,
        modifiers: KeyModifiers = [],
        timestamp: Double = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard lastBoundsPt.contains(screenPt) else { return false }
        // Interactive minimap click/drag jumps camera smoothly across the infinite world (frozen bounds during drag)!
        if showsMinimap && minimapRect(in: lastBoundsPt).contains(screenPt) {
            commitInlineEditIfNeeded()
            frozenMinimapWorldBounds = lastMinimapWorldBounds.isEmpty ? computeBoardWorldBounds() : lastMinimapWorldBounds
            jumpCameraViaMinimap(screenPt: screenPt)
            dragMode = .minimap
            isPanningOrDragging = true
            return true
        }
        // Ignore clicks landing on floating HUD toolbars so `handleAction` handles them cleanly
        if isPointInHUD(screenPt) { return false }

        let local = CGPoint(x: screenPt.x - lastBoundsPt.minX, y: screenPt.y - lastBoundsPt.minY)
        let worldPt = camera.screenToWorld(local)
        lastPointerWorldPt = worldPt

        // Clicking inside the currently edited shape positions the text caret cleanly; clicking outside commits!
        if let eid = editingShapeID {
            if let sh = state.shapes.first(where: { $0.id == eid }), sh.frameWorldPt.contains(worldPt) {
                if let editRect = editingTextRectPt, let layout = lastEditingLayout, let atlas = lastAtlas {
                    let localTextPt = CGPoint(x: screenPt.x - editRect.minX, y: screenPt.y - editRect.minY)
                    let off = layout.utf16Offset(atLocalPoint: localTextPt, atlas: atlas)
                    if modifiers.contains(.shift) {
                        let anchor = textEditor.selectionAnchorUTF16
                        textEditor.setSelection(utf16Range: min(anchor, off)..<max(anchor, off), anchor: anchor)
                    } else {
                        textEditor.setSelection(utf16Range: off..<off, anchor: off)
                    }
                }
                return true
            }
            commitInlineEditIfNeeded()
        }

        // Hand tool or Option-drag always pans
        if activeTool == .hand || modifiers.contains(.option) {
            camera.stopMotion()
            dragMode = .pan(lastScreenPt: local, lastTime: timestamp, velScreen: .zero)
            isPanningOrDragging = true
            return true
        }

        switch activeTool {
        case .select:
            // 1. Check 8 resize handles on a single selected shape first
            if let single = singleSelectedShape(), let handle = hitResizeHandle(screenPt: screenPt, shape: single) {
                dragMode = .resizeShape(shapeID: single.id, handle: handle, startWorldPt: worldPt, initialFrame: single.frameWorldPt)
                isPanningOrDragging = true
                return true
            }

            // 2. Hit test shapes (topmost non-frame first, then frames)
            if let hitShape = hitTestShape(atWorldPt: worldPt) {
                if clickCount >= 2 {
                    selection.handleClick(id: hitShape.id, orderedIDs: state.allItemIDs, modifiers: [])
                    beginInlineEdit(shapeID: hitShape.id)
                    return true
                }
                if !selection.isSelected(hitShape.id) || modifiers.contains(.shift) || modifiers.contains(.command) {
                    selection.handleClick(id: hitShape.id, orderedIDs: state.allItemIDs, modifiers: modifiers)
                }
                dragMode = .moveSelection(startWorldPt: worldPt, baseState: state)
                isPanningOrDragging = true
                return true
            }

            // 3. Hit test arrows or freehand strokes
            if let hitID = hitTestArrowOrStroke(atWorldPt: worldPt) {
                if !selection.isSelected(hitID) || modifiers.contains(.shift) || modifiers.contains(.command) {
                    selection.handleClick(id: hitID, orderedIDs: state.allItemIDs, modifiers: modifiers)
                }
                dragMode = .moveSelection(startWorldPt: worldPt, baseState: state)
                isPanningOrDragging = true
                return true
            }

            // 4. Empty canvas drag -> world-space marquee lasso
            if !modifiers.contains(.shift) && !modifiers.contains(.command) {
                selection.clearSelection()
            }
            selection.beginMarquee(at: worldPt, modifiers: modifiers)
            dragMode = .marquee
            isPanningOrDragging = true
            return true

        case .rectangle, .ellipse:
            let kind: ShapeKind = (activeTool == .ellipse) ? .ellipse : .rectangle
            provisionalShape = Shape(
                id: "__provisional_shape",
                kind: kind,
                frameWorldPt: CGRect(x: worldPt.x, y: worldPt.y, width: 2, height: 2),
                colorIndex: activeColorIndex,
                fillStyle: activeFillStyle,
                text: ""
            )
            dragMode = .createShape(kind: kind, startWorldPt: worldPt)
            isPanningOrDragging = true
            return true

        case .stickyNote:
            let id = makeID("note")
            let noteSize = CGSize(width: 196, height: 136)
            let rect = CGRect(x: worldPt.x - noteSize.width * 0.5, y: worldPt.y - noteSize.height * 0.5, width: noteSize.width, height: noteSize.height)
            var next = state
            next.shapes.append(Shape(
                id: id,
                kind: .stickyNote,
                frameWorldPt: rect,
                colorIndex: activeColorIndex == 5 ? 3 : activeColorIndex,
                fillStyle: .solid,
                text: "New sticky note\nDouble-click to edit"
            ))
            history.record(next, label: "Add Sticky Note")
            history.sealCoalescingBoundary()
            selection.handleClick(id: id, orderedIDs: next.allItemIDs, modifiers: [])
            activeTool = .select
            return true

        case .arrow:
            let fromShape = hitTestShape(atWorldPt: worldPt, includeFrames: false)
            provisionalArrow = Arrow(
                id: "__provisional_arrow",
                fromWorldPt: worldPt,
                toWorldPt: worldPt,
                fromShapeID: fromShape?.id,
                toShapeID: nil,
                colorIndex: activeColorIndex,
                dashed: dashedArrows
            )
            dragMode = .createArrow(startWorldPt: worldPt, fromShapeID: fromShape?.id)
            isPanningOrDragging = true
            return true

        case .draw:
            provisionalStroke = Stroke(id: "__provisional_ink", pointsWorldPt: [worldPt], colorIndex: activeColorIndex, widthWorldPt: 3.2)
            dragMode = .drawStroke
            isPanningOrDragging = true
            return true

        case .hand:
            return false
        }
    }

    public func handlePointerDrag(to screenPt: CGPoint, timestamp: Double = ProcessInfo.processInfo.systemUptime) {
        let local = CGPoint(x: screenPt.x - lastBoundsPt.minX, y: screenPt.y - lastBoundsPt.minY)
        let worldPt = camera.screenToWorld(local)
        lastPointerWorldPt = worldPt

        switch dragMode {
        case .none:
            break

        case .pan(let prev, let prevTime, let prevVel):
            let dx = local.x - prev.x
            let dy = local.y - prev.y
            camera.pan(byScreenDelta: CGPoint(x: dx, y: dy))
            let dt = max(0.004, min(0.05, timestamp - prevTime))
            let instVel = SIMD2<Float>(Float(dx / dt), Float(dy / dt))
            let smoothVel = prevVel * 0.45 + instVel * 0.55
            dragMode = .pan(lastScreenPt: local, lastTime: timestamp, velScreen: smoothVel)

        case .minimap:
            jumpCameraViaMinimap(screenPt: screenPt)

        case .moveSelection(let startWorld, let baseState):
            var dx = worldPt.x - startWorld.x
            var dy = worldPt.y - startWorld.y
            let sel = selection.selectedIDs

            // Magnetic Smart Alignment Guides (Figma / tldraw style) against visible sibling shapes
            var guides: [SnapEngine.Guide] = []
            if snapEnabled {
                var movingUnion = CGRect.null
                for s in baseState.shapes where sel.contains(s.id) {
                    let moved = s.frameWorldPt.offsetBy(dx: dx, dy: dy)
                    movingUnion = movingUnion.isNull ? moved : movingUnion.union(moved)
                }
                if !movingUnion.isNull {
                    let visWorld = camera.visibleWorldRect(viewportPt: lastBoundsPt.size, overscanPt: 120)
                    let targets = baseState.shapes.compactMap { s -> CGRect? in
                        guard !sel.contains(s.id), s.kind != .frame, visWorld.intersects(s.frameWorldPt) else { return nil }
                        return s.frameWorldPt
                    }
                    let thresh = CGFloat(6.5 / max(0.2, camera.zoom))
                    let snap = SnapEngine.snapMove(candidateRect: movingUnion, targets: targets, thresholdWorldPt: thresh)
                    dx += snap.deltaX
                    dy += snap.deltaY
                    guides = snap.guides
                }
            }
            activeSnapGuides = guides

            var next = baseState
            for i in next.shapes.indices where sel.contains(next.shapes[i].id) {
                next.shapes[i].frameWorldPt = baseState.shapes[i].frameWorldPt.offsetBy(dx: dx, dy: dy)
            }
            for i in next.arrows.indices where sel.contains(next.arrows[i].id) {
                if next.arrows[i].fromShapeID == nil {
                    next.arrows[i].fromWorldPt = CGPoint(x: baseState.arrows[i].fromWorldPt.x + dx, y: baseState.arrows[i].fromWorldPt.y + dy)
                }
                if next.arrows[i].toShapeID == nil {
                    next.arrows[i].toWorldPt = CGPoint(x: baseState.arrows[i].toWorldPt.x + dx, y: baseState.arrows[i].toWorldPt.y + dy)
                }
            }
            for i in next.strokes.indices where sel.contains(next.strokes[i].id) {
                next.strokes[i].pointsWorldPt = baseState.strokes[i].pointsWorldPt.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            }
            history.record(next, label: "Move", coalesceKey: "canvas.move", timestamp: timestamp)

        case .resizeShape(let shapeID, let handle, let startWorld, let initial):
            let dx = worldPt.x - startWorld.x
            let dy = worldPt.y - startWorld.y
            var minX = initial.minX, maxX = initial.maxX, minY = initial.minY, maxY = initial.maxY
            let minDim: CGFloat = 44
            switch handle {
            case .nw: minX = min(maxX - minDim, initial.minX + dx); minY = min(maxY - minDim, initial.minY + dy)
            case .n:  minY = min(maxY - minDim, initial.minY + dy)
            case .ne: maxX = max(minX + minDim, initial.maxX + dx); minY = min(maxY - minDim, initial.minY + dy)
            case .e:  maxX = max(minX + minDim, initial.maxX + dx)
            case .se: maxX = max(minX + minDim, initial.maxX + dx); maxY = max(minY + minDim, initial.maxY + dy)
            case .s:  maxY = max(minY + minDim, initial.maxY + dy)
            case .sw: minX = min(maxX - minDim, initial.minX + dx); maxY = max(minY + minDim, initial.maxY + dy)
            case .w:  minX = min(maxX - minDim, initial.minX + dx)
            }
            var guides: [SnapEngine.Guide] = []
            if snapEnabled {
                let visWorld = camera.visibleWorldRect(viewportPt: lastBoundsPt.size, overscanPt: 120)
                let targets = state.shapes.compactMap { s -> CGRect? in
                    guard s.id != shapeID, s.kind != .frame, visWorld.intersects(s.frameWorldPt) else { return nil }
                    return s.frameWorldPt
                }
                let thresh = CGFloat(6.5 / max(0.2, camera.zoom))
                if handle == .w || handle == .nw || handle == .sw {
                    let r = SnapEngine.snapEdge(valueWorldPt: minX, axis: .vertical, targets: targets, thresholdWorldPt: thresh, activeSpanMin: minY, activeSpanMax: maxY)
                    if maxX - r.snappedValue >= minDim { minX = r.snappedValue; if let g = r.guide { guides.append(g) } }
                } else if handle == .e || handle == .ne || handle == .se {
                    let r = SnapEngine.snapEdge(valueWorldPt: maxX, axis: .vertical, targets: targets, thresholdWorldPt: thresh, activeSpanMin: minY, activeSpanMax: maxY)
                    if r.snappedValue - minX >= minDim { maxX = r.snappedValue; if let g = r.guide { guides.append(g) } }
                }
                if handle == .n || handle == .nw || handle == .ne {
                    let r = SnapEngine.snapEdge(valueWorldPt: minY, axis: .horizontal, targets: targets, thresholdWorldPt: thresh, activeSpanMin: minX, activeSpanMax: maxX)
                    if maxY - r.snappedValue >= minDim { minY = r.snappedValue; if let g = r.guide { guides.append(g) } }
                } else if handle == .s || handle == .sw || handle == .se {
                    let r = SnapEngine.snapEdge(valueWorldPt: maxY, axis: .horizontal, targets: targets, thresholdWorldPt: thresh, activeSpanMin: minX, activeSpanMax: maxX)
                    if r.snappedValue - minY >= minDim { maxY = r.snappedValue; if let g = r.guide { guides.append(g) } }
                }
            }
            activeSnapGuides = guides
            var next = state
            if let idx = next.shapes.firstIndex(where: { $0.id == shapeID }) {
                next.shapes[idx].frameWorldPt = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                history.record(next, label: "Resize", coalesceKey: "canvas.resize.\(shapeID)", timestamp: timestamp)
            }

        case .marquee:
            let byID = shapeLookup(state.shapes)
            var frames: [(id: String, rectPt: CGRect)] = []
            frames.reserveCapacity(state.shapes.count + state.arrows.count + state.strokes.count)
            for s in state.shapes where s.kind != .frame {
                frames.append((id: s.id, rectPt: s.frameWorldPt))
            }
            for a in state.arrows {
                let (p0, p1) = resolvedArrowEndpoints(a, shapesByID: byID)
                let r = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: max(4, abs(p1.x - p0.x)), height: max(4, abs(p1.y - p0.y)))
                frames.append((id: a.id, rectPt: r))
            }
            for st in state.strokes {
                frames.append((id: st.id, rectPt: st.worldBounds))
            }
            selection.updateMarquee(to: worldPt, itemFrames: frames)

        case .createShape(_, let startWorld):
            let rect = CGRect(
                x: min(startWorld.x, worldPt.x),
                y: min(startWorld.y, worldPt.y),
                width: max(48, abs(worldPt.x - startWorld.x)),
                height: max(36, abs(worldPt.y - startWorld.y))
            )
            provisionalShape?.frameWorldPt = rect

        case .createArrow(_, let fromShapeID):
            let toShape = hitTestShape(atWorldPt: worldPt, includeFrames: false)
            let boundTarget = (toShape?.id != fromShapeID) ? toShape?.id : nil
            provisionalArrow?.toWorldPt = worldPt
            provisionalArrow?.toShapeID = boundTarget

        case .drawStroke:
            let minDist = CGFloat(max(1.5, 2.5 / max(0.25, camera.zoom)))
            if let last = provisionalStroke?.pointsWorldPt.last {
                let dist = hypot(worldPt.x - last.x, worldPt.y - last.y)
                if dist >= minDist {
                    provisionalStroke?.pointsWorldPt.append(worldPt)
                }
            }
        }
    }

    public func handlePointerUp() {
        switch dragMode {
        case .pan(_, _, let vel):
            camera.endPan(velocityScreenPtPerSec: vel)
        case .moveSelection, .resizeShape:
            history.sealCoalescingBoundary()
        case .createShape(let kind, _):
            if var draft = provisionalShape {
                if draft.frameWorldPt.width < 12 && draft.frameWorldPt.height < 12 {
                    let o = draft.frameWorldPt.origin
                    draft.frameWorldPt = CGRect(x: o.x - 90, y: o.y - 52, width: 180, height: 104)
                }
                let committedID = makeID(kind == .ellipse ? "ellipse" : "rect")
                var next = state
                next.shapes.append(Shape(
                    id: committedID,
                    kind: draft.kind,
                    frameWorldPt: draft.frameWorldPt,
                    colorIndex: draft.colorIndex,
                    fillStyle: draft.fillStyle,
                    text: draft.text
                ))
                history.record(next, label: "Add Shape")
                history.sealCoalescingBoundary()
                selection.handleClick(id: committedID, orderedIDs: next.allItemIDs, modifiers: [])
            }
            provisionalShape = nil
            activeTool = .select
        case .drawStroke:
            if let draft = provisionalStroke, draft.pointsWorldPt.count >= 2 {
                let committedID = makeID("ink")
                var next = state
                next.strokes.append(Stroke(
                    id: committedID,
                    pointsWorldPt: draft.pointsWorldPt,
                    colorIndex: draft.colorIndex,
                    widthWorldPt: draft.widthWorldPt
                ))
                history.record(next, label: "Freehand Draw")
                history.sealCoalescingBoundary()
            }
            provisionalStroke = nil
        case .createArrow(let startWorld, _):
            // Only commit valid arrows into history so accidental taps/cancels never pollute undo/redo!
            if let draft = provisionalArrow,
               draft.toShapeID != nil || hypot(draft.toWorldPt.x - startWorld.x, draft.toWorldPt.y - startWorld.y) >= 10 {
                let committedID = makeID("arrow")
                var next = state
                next.arrows.append(Arrow(
                    id: committedID,
                    fromWorldPt: draft.fromWorldPt,
                    toWorldPt: draft.toWorldPt,
                    fromShapeID: draft.fromShapeID,
                    toShapeID: draft.toShapeID,
                    colorIndex: draft.colorIndex,
                    dashed: draft.dashed
                ))
                history.record(next, label: "Add Arrow")
                history.sealCoalescingBoundary()
                selection.handleClick(id: committedID, orderedIDs: next.allItemIDs, modifiers: [])
            }
            provisionalArrow = nil
            activeTool = .select
        case .marquee:
            selection.endMarquee()
        case .minimap, .none:
            break
        }
        activeSnapGuides.removeAll(keepingCapacity: true)
        frozenMinimapWorldBounds = nil
        dragMode = .none
        isPanningOrDragging = false
    }

    // MARK: - Geometry & Hit Helpers

    private func shapeLookup(_ shapes: [Shape]) -> [String: Shape] {
        Dictionary(shapes.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    private func singleSelectedShape() -> Shape? {
        guard selection.selectedIDs.count == 1, let id = selection.selectedIDs.first else { return nil }
        return state.shapes.first(where: { $0.id == id })
    }

    private func hitTestShape(atWorldPt pt: CGPoint, includeFrames: Bool = true) -> Shape? {
        // Non-frame shapes sit visually above frames
        if let hit = state.shapes.reversed().first(where: { $0.kind != .frame && $0.frameWorldPt.contains(pt) }) {
            return hit
        }
        if includeFrames {
            // Frame hit-tests along its border or top title strip so clicking inside a frame still drags marquee!
            let borderSlop = CGFloat(max(8, 12 / max(0.25, camera.zoom)))
            for f in state.shapes.reversed() where f.kind == .frame {
                let outer = f.frameWorldPt.insetBy(dx: -borderSlop, dy: -borderSlop)
                let inner = f.frameWorldPt.insetBy(dx: borderSlop, dy: borderSlop)
                let titleBar = CGRect(x: f.frameWorldPt.minX, y: f.frameWorldPt.minY, width: f.frameWorldPt.width, height: 28)
                if titleBar.contains(pt) || (outer.contains(pt) && !inner.contains(pt)) {
                    return f
                }
            }
        }
        return nil
    }

    private func hitTestArrowOrStroke(atWorldPt pt: CGPoint) -> String? {
        let slop = CGFloat(max(6, 10 / max(0.25, camera.zoom)))
        let byID = shapeLookup(state.shapes)
        for st in state.strokes.reversed() {
            guard st.worldBounds.insetBy(dx: -slop, dy: -slop).contains(pt) else { continue }
            for i in 0..<max(0, st.pointsWorldPt.count - 1) {
                if distanceToSegment(pt, st.pointsWorldPt[i], st.pointsWorldPt[i + 1]) <= slop {
                    return st.id
                }
            }
        }
        for a in state.arrows.reversed() {
            let (p0, p1) = resolvedArrowEndpoints(a, shapesByID: byID)
            if distanceToSegment(pt, p0, p1) <= slop * 1.4 {
                return a.id
            }
        }
        return nil
    }

    private func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let vx = b.x - a.x, vy = b.y - a.y
        let len2 = vx * vx + vy * vy
        guard len2 > 1e-6 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2))
        let px = a.x + t * vx, py = a.y + t * vy
        return hypot(p.x - px, p.y - py)
    }

    private func handleScreenCenters(for shape: Shape) -> [(ResizeHandle, CGPoint)] {
        let r = camera.worldToScreen(shape.frameWorldPt).offsetBy(dx: lastBoundsPt.minX, dy: lastBoundsPt.minY)
        return [
            (.nw, CGPoint(x: r.minX, y: r.minY)),
            (.n,  CGPoint(x: r.midX, y: r.minY)),
            (.ne, CGPoint(x: r.maxX, y: r.minY)),
            (.e,  CGPoint(x: r.maxX, y: r.midY)),
            (.se, CGPoint(x: r.maxX, y: r.maxY)),
            (.s,  CGPoint(x: r.midX, y: r.maxY)),
            (.sw, CGPoint(x: r.minX, y: r.maxY)),
            (.w,  CGPoint(x: r.minX, y: r.midY))
        ]
    }

    private func hitResizeHandle(screenPt: CGPoint, shape: Shape) -> ResizeHandle? {
        for (h, center) in handleScreenCenters(for: shape) {
            if hypot(screenPt.x - center.x, screenPt.y - center.y) <= 9.0 {
                return h
            }
        }
        return nil
    }

    /// Computes clean border anchor points when an arrow is bound to source/target shapes.
    private func resolvedArrowEndpoints(_ arrow: Arrow, shapesByID: [String: Shape]) -> (CGPoint, CGPoint) {
        let srcShape = arrow.fromShapeID.flatMap { shapesByID[$0] }
        let dstShape = arrow.toShapeID.flatMap { shapesByID[$0] }
        let rawSrc = srcShape.map { CGPoint(x: $0.frameWorldPt.midX, y: $0.frameWorldPt.midY) } ?? arrow.fromWorldPt
        let rawDst = dstShape.map { CGPoint(x: $0.frameWorldPt.midX, y: $0.frameWorldPt.midY) } ?? arrow.toWorldPt
        let p0 = srcShape.map { borderAnchor(of: $0, toward: rawDst) } ?? rawSrc
        let p1 = dstShape.map { borderAnchor(of: $0, toward: rawSrc) } ?? rawDst
        return (p0, p1)
    }

    private func borderAnchor(of shape: Shape, toward target: CGPoint) -> CGPoint {
        let rect = shape.frameWorldPt
        let cx = rect.midX, cy = rect.midY
        let dx = target.x - cx, dy = target.y - cy
        let hw = max(1, rect.width * 0.5), hh = max(1, rect.height * 0.5)
        if abs(dx) < 1e-4 && abs(dy) < 1e-4 { return CGPoint(x: rect.maxX, y: cy) }
        if shape.kind == .ellipse {
            let norm = hypot(dx / hw, dy / hh)
            let s = norm > 1e-6 ? (1.0 / norm) : 1.0
            return CGPoint(x: cx + dx * s, y: cy + dy * s)
        }
        let sx = abs(dx) > 1e-4 ? hw / abs(dx) : CGFloat.greatestFiniteMagnitude
        let sy = abs(dy) > 1e-4 ? hh / abs(dy) : CGFloat.greatestFiniteMagnitude
        let t = min(sx, sy)
        return CGPoint(x: cx + dx * t, y: cy + dy * t)
    }

    private var showsZoomPill: Bool { lastBoundsPt.width >= 860 }
    private var showsMinimap: Bool { showMinimap && lastBoundsPt.width >= 860 }
    private var isCompactStyleBar: Bool { lastBoundsPt.width < 560 }

    private func dockRect(in boundsPt: CGRect) -> CGRect {
        let w: CGFloat = min(boundsPt.width - 24, 464)
        return CGRect(x: boundsPt.midX - w * 0.5, y: boundsPt.maxY - 62, width: w, height: 48)
    }

    private func styleBarRect(in boundsPt: CGRect) -> CGRect {
        let maxW: CGFloat = boundsPt.width < 560 ? min(boundsPt.width - 24, 332) : min(boundsPt.width - 32, 486)
        return CGRect(x: boundsPt.maxX - maxW - 12, y: boundsPt.minY + 12, width: maxW, height: 40)
    }

    private func zoomPillRect(in boundsPt: CGRect) -> CGRect {
        CGRect(x: boundsPt.minX + 16, y: boundsPt.maxY - 54, width: 240, height: 40)
    }

    private func minimapRect(in boundsPt: CGRect) -> CGRect {
        CGRect(x: boundsPt.maxX - 180, y: boundsPt.maxY - 120, width: 164, height: 104)
    }

    private func computeBoardWorldBounds() -> CGRect {
        var union = camera.visibleWorldRect(viewportPt: lastBoundsPt.size, overscanPt: 0)
        for s in state.shapes {
            union = union.union(s.frameWorldPt)
        }
        return union.insetBy(dx: -80, dy: -80)
    }

    private func jumpCameraViaMinimap(screenPt: CGPoint) {
        let mm = minimapRect(in: lastBoundsPt)
        let pad: CGFloat = 8
        let inner = mm.insetBy(dx: pad, dy: pad)
        let worldBounds = frozenMinimapWorldBounds ?? (lastMinimapWorldBounds.isEmpty ? computeBoardWorldBounds() : lastMinimapWorldBounds)
        guard inner.width > 4, inner.height > 4, worldBounds.width > 1, worldBounds.height > 1 else { return }
        let fx = max(0, min(1, (screenPt.x - inner.minX) / inner.width))
        let fy = max(0, min(1, (screenPt.y - inner.minY) / inner.height))
        let targetWorldCenter = CGPoint(
            x: worldBounds.minX + fx * worldBounds.width,
            y: worldBounds.minY + fy * worldBounds.height
        )
        let z = CGFloat(max(camera.minZoom, camera.zoom))
        camera.stopMotion()
        camera.originWorldPt = CGPoint(
            x: targetWorldCenter.x - (lastBoundsPt.width * 0.5) / z,
            y: targetWorldCenter.y - (lastBoundsPt.height * 0.5) / z
        )
    }

    public func isPointInHUD(_ pt: CGPoint) -> Bool {
        dockRect(in: lastBoundsPt).contains(pt)
            || styleBarRect(in: lastBoundsPt).contains(pt)
            || (showsZoomPill && zoomPillRect(in: lastBoundsPt).contains(pt))
            || (showsMinimap && minimapRect(in: lastBoundsPt).contains(pt))
    }

    // MARK: - 120 Hz Metal Render Scene Builder

    public func draw(into ctx: RenderContext, boundsPt: CGRect, hoveredID: String?, focusedID: String? = nil) {
        lastBoundsPt = boundsPt
        lastAtlas = ctx.atlas
        guard boundsPt.width > 40, boundsPt.height > 40 else { return }
        if !hasFittedInitial {
            hasFittedInitial = true
            fitAll(animated: false)
        }

        let isLight = ctx.palette.isLight
        let z = CGFloat(camera.zoom)
        if !(gpuBackdropEnabled && gpuBackdropReady) {
            let canvasBg = isLight ? SIMD4<Float>(0.965, 0.968, 0.978, 1.0) : SIMD4<Float>(0.075, 0.082, 0.098, 1.0)
            ctx.addRect(boundsPt, radiusPt: 0, fill: canvasBg, clipPt: boundsPt, layer: .baseChrome)
        }

        // Register horizontal scroll zone covering the canvas so macOS 2-finger trackpad delivers both X and Y pan!
        ctx.registerScrollZone(id: horizontalScrollZoneID, rectPt: boundsPt, isHorizontal: true)

        // 1. Adaptive LOD infinite world dot grid (independently bounded X/Y loops with strict progress guards)
        let visWorld = camera.visibleWorldRect(viewportPt: boundsPt.size, overscanPt: 48)
        let stepW = camera.adaptiveGridStep(baseWorldStep: 28, minScreenStepPt: 22)
        if stepW.isFinite && stepW > 0 && visWorld.minX.isFinite && visWorld.maxX.isFinite && visWorld.minY.isFinite && visWorld.maxY.isFinite {
            let startX = floor(visWorld.minX / stepW) * stepW
            let startY = floor(visWorld.minY / stepW) * stepW
            let dotCol = isLight ? SIMD4<Float>(0.10, 0.14, 0.22, 0.16) : SIMD4<Float>(0.78, 0.84, 0.96, 0.16)
            let majorCol = isLight ? SIMD4<Float>(0.10, 0.14, 0.22, 0.30) : SIMD4<Float>(0.78, 0.84, 0.96, 0.30)
            let majorStep = stepW * 4
            var wx = startX
            var dots = 0
            var xIter = 0
            while wx <= visWorld.maxX && dots < 1600 && xIter < 128 {
                let isMajorX = abs(wx.truncatingRemainder(dividingBy: majorStep)) < 0.5
                var wy = startY
                var yIter = 0
                while wy <= visWorld.maxY && dots < 1600 && yIter < 128 {
                    let sp = camera.worldToScreen(CGPoint(x: wx, y: wy))
                    let px = boundsPt.minX + sp.x
                    let py = boundsPt.minY + sp.y
                    let isMajor = isMajorX && abs(wy.truncatingRemainder(dividingBy: majorStep)) < 0.5
                    let r: CGFloat = isMajor ? 1.5 : 1.0
                    ctx.addRect(CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2), radiusPt: Float(r), fill: isMajor ? majorCol : dotCol, clipPt: boundsPt, layer: .baseChrome)
                    let nextWY = wy + stepW
                    guard nextWY > wy else { break }
                    wy = nextWY
                    dots += 1
                    yIter += 1
                }
                let nextWX = wx + stepW
                guard nextWX > wx else { break }
                wx = nextWX
                xIter += 1
            }
        }

        let st = state
        let byID = shapeLookup(st.shapes)
        var visibleCount = 0

        // 2. Frame containers (drawn underneath everything)
        for shape in st.shapes where shape.kind == .frame && visWorld.intersects(shape.frameWorldPt) {
            visibleCount += 1
            drawShape(shape, into: ctx, boundsPt: boundsPt, z: z, isLight: isLight, isSelected: selection.isSelected(shape.id), isHovered: hoveredID == shape.id)
        }

        // 3. Mode 11 Analytical GPU Bound Bezier Arrows + Arrowheads (convex-hull culled!)
        let strokeW = max(1.4, 2.4 * camera.zoom)
        let glowR = 1.6 * camera.zoom
        let arrowPad = CGFloat(strokeW + glowR + 14.0)
        let arrowsToDraw = provisionalArrow.map { st.arrows + [$0] } ?? st.arrows
        for arrow in arrowsToDraw {
            let (w0, w3) = resolvedArrowEndpoints(arrow, shapesByID: byID)
            let p0 = camera.worldToScreen(w0).applying(CGAffineTransform(translationX: boundsPt.minX, y: boundsPt.minY))
            let p3 = camera.worldToScreen(w3).applying(CGAffineTransform(translationX: boundsPt.minX, y: boundsPt.minY))
            let dx = p3.x - p0.x, dy = p3.y - p0.y
            let ctrlOffset = max(32 * z, min(140 * z, hypot(dx, dy) * 0.34))
            let horizDominant = abs(dx) >= abs(dy) * 0.6
            let p1 = horizDominant
                ? CGPoint(x: p0.x + (dx >= 0 ? ctrlOffset : -ctrlOffset), y: p0.y)
                : CGPoint(x: p0.x, y: p0.y + (dy >= 0 ? ctrlOffset : -ctrlOffset))
            let p2 = horizDominant
                ? CGPoint(x: p3.x - (dx >= 0 ? ctrlOffset : -ctrlOffset), y: p3.y)
                : CGPoint(x: p3.x, y: p3.y - (dy >= 0 ? ctrlOffset : -ctrlOffset))

            let minX = min(min(p0.x, p1.x), min(p2.x, p3.x)) - arrowPad
            let maxX = max(max(p0.x, p1.x), max(p2.x, p3.x)) + arrowPad
            let minY = min(min(p0.y, p1.y), min(p2.y, p3.y)) - arrowPad
            let maxY = max(max(p0.y, p1.y), max(p2.y, p3.y)) + arrowPad
            let hull = CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
            guard hull.intersects(boundsPt) else { continue }
            visibleCount += 1

            let isSel = selection.isSelected(arrow.id)
            let sw = Self.swatches[max(0, min(Self.swatches.count - 1, arrow.colorIndex))].color
            let col = isSel ? ctx.palette.accent : sw
            if arrow.dashed {
                let segs = 20
                for s in 0..<segs where s % 2 == 0 {
                    let t0 = CGFloat(s) / CGFloat(segs)
                    let t1 = CGFloat(s + 1) / CGFloat(segs)
                    let q0 = evalCubic(p0, p1, p2, p3, t0)
                    let q1 = evalCubic(p0, p1, p2, p3, t1)
                    ctx.addLine(from: q0, to: q1, widthPt: isSel ? strokeW * 1.45 : strokeW, color: col, glowRadiusPt: isSel ? glowR * 1.8 : glowR, clipPt: boundsPt, layer: .baseChrome)
                }
            } else {
                ctx.addCubicBezier(
                    from: p0,
                    control1: p1,
                    control2: p2,
                    to: p3,
                    widthPt: isSel ? strokeW * 1.45 : strokeW,
                    color: col,
                    endColor: col,
                    glowRadiusPt: isSel ? glowR * 1.8 : glowR,
                    clipPt: boundsPt,
                    layer: .baseChrome
                )
            }

            // Analytical arrowhead tangent from p2 -> p3
            let tx = p3.x - p2.x, ty = p3.y - p2.y
            let tLen = hypot(tx, ty)
            if tLen > 0.5 {
                let ux = tx / tLen, uy = ty / tLen
                let headLen = max(7, 11 * z)
                let headWing = max(4, 6.2 * z)
                let backX = p3.x - ux * headLen, backY = p3.y - uy * headLen
                let leftPt = CGPoint(x: backX - uy * headWing, y: backY + ux * headWing)
                let rightPt = CGPoint(x: backX + uy * headWing, y: backY - ux * headWing)
                ctx.addLine(from: leftPt, to: p3, widthPt: strokeW, color: col, clipPt: boundsPt, layer: .baseChrome)
                ctx.addLine(from: rightPt, to: p3, widthPt: strokeW, color: col, clipPt: boundsPt, layer: .baseChrome)
            }
        }

        // 4. Non-frame Shapes & Sticky Notes (viewport-culled, including live provisional draft shape!)
        editingTextRectPt = nil
        let shapesToDraw = provisionalShape.map { st.shapes + [$0] } ?? st.shapes
        for shape in shapesToDraw where shape.kind != .frame && visWorld.intersects(shape.frameWorldPt) {
            visibleCount += 1
            drawShape(shape, into: ctx, boundsPt: boundsPt, z: z, isLight: isLight, isSelected: selection.isSelected(shape.id), isHovered: hoveredID == shape.id)
        }

        // 5. Mode 11 Analytical GPU Freehand Ink Polylines (viewport-culled, including live provisional stroke!)
        let strokesToDraw = provisionalStroke.map { st.strokes + [$0] } ?? st.strokes
        for stroke in strokesToDraw where stroke.pointsWorldPt.count >= 2 && visWorld.intersects(stroke.worldBounds) {
            visibleCount += 1
            let isSel = selection.isSelected(stroke.id)
            let sw = Self.swatches[max(0, min(Self.swatches.count - 1, stroke.colorIndex))].color
            let col = isSel ? ctx.palette.accent : sw
            let screenPts = stroke.pointsWorldPt.map { wp -> CGPoint in
                let sp = camera.worldToScreen(wp)
                return CGPoint(x: boundsPt.minX + sp.x, y: boundsPt.minY + sp.y)
            }
            ctx.addPolyline(
                screenPts,
                widthPt: max(1.4, stroke.widthWorldPt * camera.zoom * (isSel ? 1.35 : 1.0)),
                color: col,
                glowRadiusPt: isSel ? 2.2 * camera.zoom : 0.6 * camera.zoom,
                clipPt: boundsPt,
                layer: .glassChrome
            )
        }

        // 6. Selection Bounding Box & 8 Interactive Resize Handles (single selected shape)
        if let single = singleSelectedShape(), visWorld.intersects(single.frameWorldPt), editingShapeID != single.id {
            let r = camera.worldToScreen(single.frameWorldPt).offsetBy(dx: boundsPt.minX, dy: boundsPt.minY)
            let ac = ctx.palette.accent
            ctx.addRect(r.insetBy(dx: -1.5, dy: -1.5), radiusPt: 3, fill: .zero, border: ac, borderWidthPt: 1.5, clipPt: boundsPt, layer: .overlay)
            for (h, center) in handleScreenCenters(for: single) {
                let isHov = activeHoverHandle == h
                let hs: CGFloat = isHov ? 9.5 : 7.5
                let hRect = CGRect(x: center.x - hs * 0.5, y: center.y - hs * 0.5, width: hs, height: hs)
                ctx.addRect(hRect, radiusPt: 2.5, fill: SIMD4(1, 1, 1, 1), border: ac, borderWidthPt: isHov ? 2.0 : 1.5, clipPt: boundsPt, layer: .overlay)
            }
        }

        // 7. World-space Marquee Lasso
        if let mWorld = selection.marqueeRectPt {
            let mScreen = camera.worldToScreen(mWorld).offsetBy(dx: boundsPt.minX, dy: boundsPt.minY)
            if mScreen.width > 1 || mScreen.height > 1 {
                let ac = ctx.palette.accent
                ctx.addRect(mScreen, radiusPt: 4, fill: SIMD4(ac.x, ac.y, ac.z, 0.14), border: SIMD4(ac.x, ac.y, ac.z, 0.90), borderWidthPt: 1.25, clipPt: boundsPt, layer: .overlay)
            }
        }

        // 7b. Magnetic Smart Alignment Guides (glowing coral-magenta GPU lines during drag/resize!)
        if !activeSnapGuides.isEmpty {
            let guideCol = SIMD4<Float>(1.0, 0.24, 0.52, 0.95)
            for g in activeSnapGuides {
                let p0: CGPoint
                let p1: CGPoint
                switch g.axis {
                case .vertical:
                    let s0 = camera.worldToScreen(CGPoint(x: g.positionWorldPt, y: g.spanMinWorldPt))
                    let s1 = camera.worldToScreen(CGPoint(x: g.positionWorldPt, y: g.spanMaxWorldPt))
                    p0 = CGPoint(x: boundsPt.minX + s0.x, y: boundsPt.minY + s0.y)
                    p1 = CGPoint(x: boundsPt.minX + s1.x, y: boundsPt.minY + s1.y)
                case .horizontal:
                    let s0 = camera.worldToScreen(CGPoint(x: g.spanMinWorldPt, y: g.positionWorldPt))
                    let s1 = camera.worldToScreen(CGPoint(x: g.spanMaxWorldPt, y: g.positionWorldPt))
                    p0 = CGPoint(x: boundsPt.minX + s0.x, y: boundsPt.minY + s0.y)
                    p1 = CGPoint(x: boundsPt.minX + s1.x, y: boundsPt.minY + s1.y)
                }
                ctx.addLine(from: p0, to: p1, widthPt: 1.35, color: guideCol, glowRadiusPt: 2.0, clipPt: boundsPt, layer: .overlay)
            }
        }

        lastVisibleCount = visibleCount
        lastTotalCount = st.shapes.count + st.arrows.count + st.strokes.count

        // 8. Floating Liquid Glass HUD (Tool Dock + Style Inspector + Zoom/Telemetry Pill)
        drawFloatingHUD(into: ctx, boundsPt: boundsPt, hoveredID: hoveredID, focusedID: focusedID, isLight: isLight)
    }

    private func drawShape(
        _ shape: Shape,
        into ctx: RenderContext,
        boundsPt: CGRect,
        z: CGFloat,
        isLight: Bool,
        isSelected: Bool,
        isHovered: Bool
    ) {
        let rect = camera.worldToScreen(shape.frameWorldPt).offsetBy(dx: boundsPt.minX, dy: boundsPt.minY)
        let swatch = Self.swatches[max(0, min(Self.swatches.count - 1, shape.colorIndex))]
        let accent = swatch.color
        let isEditing = (editingShapeID == shape.id)

        switch shape.kind {
        case .frame:
            let radius = Float(max(8, 16 * z))
            let bg = isLight ? SIMD4<Float>(0.50, 0.56, 0.66, 0.04) : SIMD4<Float>(0.70, 0.78, 0.92, 0.04)
            let border = isSelected ? ctx.palette.accent : (isLight ? SIMD4<Float>(0.18, 0.22, 0.30, 0.26) : SIMD4<Float>(0.76, 0.82, 0.94, 0.24))
            ctx.addRect(rect, radiusPt: radius, fill: bg, border: border, borderWidthPt: isSelected ? 2.0 : 1.0, clipPt: boundsPt, layer: .baseChrome)
            if z >= 0.30 && !shape.text.isEmpty {
                ctx.drawText(
                    shape.text,
                    xPt: Float(rect.minX + 12 * z),
                    yPt: Float(rect.minY + 9 * z),
                    role: .semibold,
                    sizePt: max(8, 10.5 * z),
                    color: ctx.palette.textMuted,
                    maxWidthPt: max(20, rect.width - 24 * z),
                    clipPt: rect.intersection(boundsPt),
                    layer: .baseChrome
                )
            }
            return

        case .stickyNote:
            let radius = Float(max(6, 12 * z))
            let fill = isLight ? swatch.stickyLight : swatch.stickyDark
            let border = isSelected ? ctx.palette.accent : SIMD4(accent.x, accent.y, accent.z, isLight ? 0.42 : 0.55)
            ctx.addSoftShadow(rect, radiusPt: radius, sigmaPt: 16 * camera.zoom, offsetYPt: 8 * camera.zoom, color: SIMD4(0, 0, 0, isLight ? 0.16 : 0.34), clipPt: boundsPt, layer: .glassChrome)
            ctx.addRect(rect, radiusPt: radius, fill: fill, border: border, borderWidthPt: isSelected ? 2.0 : 1.0, clipPt: boundsPt, layer: .glassChrome)
            // Subtle top color strip
            let stripRect = CGRect(x: rect.minX + 1, y: rect.minY + 1, width: max(0, rect.width - 2), height: max(2.5, 4.5 * z))
            ctx.addRect(stripRect, radiusPt: Float(max(2, 3 * z)), fill: SIMD4(accent.x, accent.y, accent.z, 0.72), clipPt: rect.intersection(boundsPt), layer: .glassChrome)

        case .rectangle, .ellipse:
            let radius: Float = shape.kind == .ellipse
                ? Float(min(rect.width, rect.height) * 0.5)
                : Float(max(6, 16 * z))
            let border = isSelected ? ctx.palette.accent : (isHovered ? accent : SIMD4(accent.x, accent.y, accent.z, 0.55))
            let bw: Float = isSelected ? 2.2 : (shape.fillStyle == .outline ? 2.0 : 1.0)
            if shape.fillStyle != .outline {
                ctx.addSoftShadow(rect, radiusPt: radius, sigmaPt: 14 * camera.zoom, offsetYPt: 6 * camera.zoom, color: SIMD4(0, 0, 0, isLight ? 0.14 : 0.30), clipPt: boundsPt, layer: .glassChrome)
            }
            switch shape.fillStyle {
            case .glass:
                ctx.addLiquidGlass(
                    rect,
                    radiusPt: radius,
                    tint: SIMD4(accent.x, accent.y, accent.z, isLight ? 0.12 : 0.16),
                    border: border,
                    borderWidthPt: bw,
                    clipPt: boundsPt,
                    layer: .glassChrome
                )
            case .solid:
                let solidBg = SIMD4(accent.x, accent.y, accent.z, isLight ? 0.22 : 0.30)
                ctx.addRect(rect, radiusPt: radius, fill: solidBg, border: border, borderWidthPt: bw, clipPt: boundsPt, layer: .glassChrome)
            case .outline:
                let clearBg = SIMD4(accent.x, accent.y, accent.z, 0.04)
                ctx.addRect(rect, radiusPt: radius, fill: clearBg, border: border, borderWidthPt: bw, clipPt: boundsPt, layer: .glassChrome)
            }
        }

        // Text content (or live inline editor with real TextEditorLayout selection + caret!)
        let displayText = isEditing ? textEditor.text : shape.text
        if z >= 0.35 && (!displayText.isEmpty || isEditing) {
            let pad = 14 * z
            let textClip = rect.insetBy(dx: 4 * z, dy: 4 * z).intersection(boundsPt)
            let fontSize = max(8.5, 13.0 * z)
            let lineH = max(12, 17.5 * z)
            let textCol = (shape.kind == .stickyNote)
                ? (isLight ? SIMD4<Float>(0.12, 0.14, 0.18, 0.96) : SIMD4<Float>(0.96, 0.97, 0.99, 0.96))
                : ctx.palette.textPrimary

            if isEditing {
                let editW = max(24, rect.width - pad * 2)
                let layout = TextEditorLayout.compute(
                    text: displayText,
                    atlas: ctx.atlas,
                    role: .regular,
                    fontSizePt: fontSize,
                    lineHeightPt: Float(lineH),
                    maxWidthPt: Float(editW),
                    multiline: true
                )
                let totalTextH = max(lineH, CGFloat(layout.totalHeightPt))
                let startY = (shape.kind == .stickyNote)
                    ? (rect.minY + 16 * z)
                    : (rect.midY - totalTextH * 0.5)
                let editOriginX = rect.minX + pad
                editingTextRectPt = CGRect(x: editOriginX, y: startY, width: editW, height: totalTextH)
                lastEditingLayout = layout
                ctx.addRect(rect.insetBy(dx: 2, dy: 2), radiusPt: Float(max(4, 10 * z)), fill: .zero, border: ctx.palette.accent, borderWidthPt: 2.0, clipPt: boundsPt, layer: .overlay)

                // Selection highlight rects (reflecting exact `textEditor.selectionUTF16`)
                let sel = textEditor.selectionUTF16
                if sel.lowerBound < sel.upperBound {
                    let selFill = SIMD4(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.30)
                    for line in layout.lines {
                        let lo = max(sel.lowerBound, line.utf16Range.lowerBound)
                        let hi = min(sel.upperBound, line.utf16Range.upperBound)
                        if hi > lo {
                            let x0 = ctx.atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: .regular, sizePt: fontSize)
                            let x1 = ctx.atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: .regular, sizePt: fontSize)
                            let hlRect = CGRect(x: editOriginX + x0, y: startY + CGFloat(line.yPt), width: max(3, x1 - x0), height: lineH)
                            ctx.addRect(hlRect, radiusPt: 3, fill: selFill, clipPt: textClip, layer: .glassChrome)
                        }
                    }
                }
                for line in layout.lines {
                    let y = startY + CGFloat(line.yPt)
                    if y + lineH < boundsPt.minY || y > boundsPt.maxY { continue }
                    ctx.drawText(line.text, xPt: Float(editOriginX), yPt: Float(y), role: .regular, sizePt: fontSize, color: textCol, maxWidthPt: editW, clipPt: textClip, layer: .glassChrome)
                }
                // Exact caret from `TextEditorLayout.caretPoint`
                let cp = layout.caretPoint(forUTF16: textEditor.caretUTF16, atlas: ctx.atlas)
                let caretX = min(rect.maxX - pad, editOriginX + CGFloat(cp.xPt))
                let caretY = startY + CGFloat(cp.yPt)
                ctx.addRect(CGRect(x: caretX, y: caretY + 1, width: 1.8, height: lineH - 2), radiusPt: 1, fill: ctx.palette.accent, clipPt: textClip, layer: .overlay)
            } else {
                let lines = displayText.split(separator: "\n", omittingEmptySubsequences: false)
                let totalTextH = CGFloat(max(1, lines.count)) * lineH
                let startY = (shape.kind == .stickyNote)
                    ? (rect.minY + 16 * z)
                    : (rect.midY - totalTextH * 0.5)
                for (li, line) in lines.enumerated() {
                    let role: FontRole = (li == 0 && shape.kind != .stickyNote) ? .semibold : .regular
                    let col = (li == 0 || shape.kind == .stickyNote) ? textCol : ctx.palette.textSecondary
                    let y = startY + CGFloat(li) * lineH
                    if y + lineH < boundsPt.minY || y > boundsPt.maxY { continue }
                    ctx.drawText(
                        String(line),
                        xPt: Float(rect.minX + pad),
                        yPt: Float(y),
                        role: role,
                        sizePt: fontSize,
                        color: col,
                        maxWidthPt: max(20, rect.width - pad * 2),
                        clipPt: textClip,
                        layer: .glassChrome
                    )
                }
            }
        }

        ctx.registerHit(HitRegion(
            id: shape.id,
            rectPt: rect.intersection(boundsPt),
            clipRectPt: boundsPt,
            zOrder: 30,
            role: .card,
            label: shape.text.isEmpty ? "\(shape.kind.rawValue) shape" : shape.text,
            value: isSelected ? "selected" : "",
            isSelected: isSelected
        ))
    }

    private func evalCubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let uu = u * u, tt = t * t
        let uuu = uu * u, ttt = tt * t
        let x = uuu * p0.x + 3 * uu * t * p1.x + 3 * u * tt * p2.x + ttt * p3.x
        let y = uuu * p0.y + 3 * uu * t * p1.y + 3 * u * tt * p2.y + ttt * p3.y
        return CGPoint(x: x, y: y)
    }

    private func drawCenteredLabel(
        _ text: String,
        in rect: CGRect,
        yPt: CGFloat,
        role: FontRole,
        sizePt: CGFloat,
        color: SIMD4<Float>,
        clipPt: CGRect,
        vibrancy: GlyphVibrancy = .none,
        into ctx: RenderContext
    ) {
        let measured = ctx.atlas.measureWidth(text: text, role: role, sizePt: sizePt)
        let x = rect.minX + max(2, (rect.width - measured) * 0.5)
        ctx.drawText(text, xPt: Float(x), yPt: Float(yPt), role: role, sizePt: sizePt, color: color, maxWidthPt: max(8, rect.width - 4), clipPt: clipPt, layer: .overlay, vibrancy: vibrancy)
    }

    private func drawFloatingHUD(into ctx: RenderContext, boundsPt: CGRect, hoveredID: String?, focusedID: String?, isLight: Bool) {
        let gPrim = ctx.glassInk(.primary)
        let gSec = ctx.glassInk(.secondary)
        let accentInk = Theme.filledForeground(on: ctx.palette.accent, increaseContrast: ctx.increaseContrast)
        let hudInk = gPrim.color
        let hudSubInk = gSec.color
        // Crisp vibrant caption ink for compact 9pt dock sublabels (higher legibility than gSec on both light & dark glass).
        let dockLabelInk = SIMD4<Float>(gPrim.color.x, gPrim.color.y, gPrim.color.z, isLight ? 0.68 : 0.58)
        let hoverFill = isLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.07) : SIMD4<Float>(1.0, 1.0, 1.0, 0.12)

        // A. Bottom-Center Floating Liquid Glass Tool Dock (tldraw-style)
        let dock = dockRect(in: boundsPt)
        ctx.addSoftShadow(dock, radiusPt: 24, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, isLight ? 0.16 : 0.36), occluderOpaque: true, clipPt: boundsPt, layer: .overlay)
        ctx.addLiquidGlass(dock, radiusPt: 24, clipPt: boundsPt, layer: .overlay)

        let tools = Tool.allCases
        let slotW = (dock.width - 12) / CGFloat(tools.count)
        for (i, tool) in tools.enumerated() {
            let btnID = "wb_tool_\(tool.rawValue)"
            let btnRect = CGRect(x: dock.minX + 6 + CGFloat(i) * slotW, y: dock.minY + 5, width: slotW - 2, height: dock.height - 10)
            let isSel = (activeTool == tool)
            let isHov = (hoveredID == btnID)
            let isFoc = (focusedID == btnID)
            if isSel {
                ctx.addRect(btnRect, radiusPt: 19, fill: ctx.palette.accent, border: isFoc ? accentInk : .zero, borderWidthPt: isFoc ? 1.5 : 0, clipPt: dock, layer: .overlay)
            } else if isHov || isFoc {
                ctx.addRect(btnRect, radiusPt: 19, fill: hoverFill, border: isFoc ? ctx.palette.accent : .zero, borderWidthPt: isFoc ? 1.5 : 0, clipPt: dock, layer: .overlay)
            }
            let iconCol: SIMD4<Float> = isSel ? accentInk : hudInk
            ctx.drawSymbol(tool.symbol, centerXPt: Float(btnRect.midX), centerYPt: Float(btnRect.minY + 14), pointSize: 13.5, role: .medium, color: iconCol, clipPt: dock, layer: .overlay, vibrancy: isSel ? .none : gPrim.vibrancy)
            drawCenteredLabel(
                "\(tool.title) \(tool.shortcutKey)",
                in: btnRect,
                yPt: btnRect.minY + 23,
                role: .medium,
                sizePt: 9.0,
                color: isSel ? SIMD4(accentInk.x, accentInk.y, accentInk.z, accentInk.w * 0.94) : dockLabelInk,
                clipPt: dock,
                vibrancy: isSel ? .none : gPrim.vibrancy,
                into: ctx
            )
            ctx.registerHit(HitRegion(
                id: btnID,
                rectPt: btnRect,
                clipRectPt: dock,
                zOrder: 80,
                role: .button,
                label: "\(tool.title) Tool (\(tool.shortcutKey))",
                isSelected: isSel
            ))
        }

        // B. Top-Right Floating Liquid Glass Style & Action Bar (adapts cleanly on compact phone widths!)
        let bar = styleBarRect(in: boundsPt)
        ctx.addSoftShadow(bar, radiusPt: 20, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, isLight ? 0.14 : 0.30), occluderOpaque: true, clipPt: boundsPt, layer: .overlay)
        ctx.addLiquidGlass(bar, radiusPt: 20, clipPt: boundsPt, layer: .overlay)

        var x = bar.minX + 12
        let swatchLimit = isCompactStyleBar ? 4 : Self.swatches.count
        for idx in 0..<swatchLimit {
            let sw = Self.swatches[idx]
            let sid = "wb_color_\(idx)"
            let r = CGRect(x: x, y: bar.midY - 9, width: 18, height: 18)
            let isSel = (activeColorIndex == idx)
            ctx.addRect(r, radiusPt: 9, fill: sw.color, border: isSel ? (isLight ? SIMD4(0.1, 0.1, 0.14, 0.9) : SIMD4(1, 1, 1, 0.95)) : SIMD4(0, 0, 0, 0.2), borderWidthPt: isSel ? 2.0 : 0.75, clipPt: bar, layer: .overlay)
            ctx.registerHit(HitRegion(id: sid, rectPt: r.insetBy(dx: -2, dy: -2), clipRectPt: bar, zOrder: 80, role: .button, label: "\(sw.name) Color", isSelected: isSel))
            x += 23
        }
        x += 6
        if !isCompactStyleBar {
            for style in FillStyle.allCases {
                let fid = "wb_fill_\(style.rawValue)"
                let r = CGRect(x: x, y: bar.midY - 12, width: 42, height: 24)
                let isSel = (activeFillStyle == style)
                ctx.addRect(r, radiusPt: 12, fill: isSel ? ctx.palette.accent : (hoveredID == fid ? hoverFill : SIMD4(0, 0, 0, 0)), clipPt: bar, layer: .overlay)
                let fillY = CGFloat(ctx.centeredTextOriginY(text: style.label, centerYPt: r.midY, role: .medium, sizePt: 10.5, applyTextScale: false))
                drawCenteredLabel(style.label, in: r, yPt: fillY, role: .medium, sizePt: 10.5, color: isSel ? accentInk : hudInk, clipPt: bar, vibrancy: isSel ? .none : gPrim.vibrancy, into: ctx)
                ctx.registerHit(HitRegion(id: fid, rectPt: r, clipRectPt: bar, zOrder: 80, role: .button, label: "\(style.label) Fill Style", isSelected: isSel))
                x += 44
            }
            x += 4
        }
        let iconButtons: [(id: String, sym: String, label: String, enabled: Bool)] = [
            ("wb_undo", "arrow.uturn.backward", "Undo", history.canUndo),
            ("wb_redo", "arrow.uturn.forward", "Redo", history.canRedo),
            ("wb_reset_board", "arrow.counterclockwise", "Reset Board", true)
        ]
        for btn in iconButtons {
            let r = CGRect(x: x, y: bar.midY - 12, width: 26, height: 24)
            if hoveredID == btn.id && btn.enabled {
                ctx.addRect(r, radiusPt: 12, fill: hoverFill, clipPt: bar, layer: .overlay)
            }
            let col = btn.enabled ? hudInk : ctx.palette.textMuted
            ctx.drawSymbol(btn.sym, centerXPt: Float(r.midX), centerYPt: Float(r.midY), pointSize: 12, role: .medium, color: col, clipPt: bar, layer: .overlay, vibrancy: btn.enabled ? gPrim.vibrancy : .none)
            ctx.registerHit(HitRegion(id: btn.id, rectPt: r, clipRectPt: bar, zOrder: 80, role: .button, label: btn.label, isEnabled: btn.enabled))
            x += 28
        }
        let stressRect = CGRect(x: x + 2, y: bar.midY - 12, width: 52, height: 24)
        if stressRect.maxX <= bar.maxX - 6 {
            let stressHovered = (hoveredID == "wb_stress_500")
            ctx.addRect(stressRect, radiusPt: 12, fill: stressHovered ? ctx.palette.accent : SIMD4(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, isLight ? 0.16 : 0.24), clipPt: bar, layer: .overlay)
            let stressY = CGFloat(ctx.centeredTextOriginY(text: "+500", centerYPt: stressRect.midY, role: .semibold, sizePt: 10.5, applyTextScale: false))
            drawCenteredLabel("+500", in: stressRect, yPt: stressY, role: .semibold, sizePt: 10.5, color: stressHovered ? accentInk : (isLight ? ctx.palette.accent : hudInk), clipPt: bar, vibrancy: (stressHovered || isLight) ? .none : gPrim.vibrancy, into: ctx)
            ctx.registerHit(HitRegion(id: "wb_stress_500", rectPt: stressRect, clipRectPt: bar, zOrder: 80, role: .button, label: "Spawn 500 Shapes Stress Test"))
        }

        let gpuRect = CGRect(x: stressRect.maxX + 6, y: bar.midY - 12, width: 46, height: 24)
        if !isCompactStyleBar && gpuRect.maxX <= bar.maxX - 6 {
            let gpuFill: SIMD4<Float> = gpuBackdropEnabled
                ? SIMD4(0.95, 0.34, 0.62, 1.0)
                : (hoveredID == "wb_toggle_gpu" ? hoverFill : SIMD4(0.5, 0.5, 0.56, isLight ? 0.14 : 0.20))
            ctx.addRect(gpuRect, radiusPt: 12, fill: gpuFill, clipPt: bar, layer: .overlay)
            let gpuInk = gpuBackdropEnabled ? Theme.filledForeground(on: gpuFill, increaseContrast: ctx.increaseContrast) : hudInk
            let gpuY = CGFloat(ctx.centeredTextOriginY(text: "GPU", centerYPt: gpuRect.midY, role: .semibold, sizePt: 10.5, applyTextScale: false))
            drawCenteredLabel("GPU", in: gpuRect, yPt: gpuY, role: .semibold, sizePt: 10.5, color: gpuInk, clipPt: bar, vibrancy: gpuBackdropEnabled ? .none : gPrim.vibrancy, into: ctx)
            ctx.registerHit(HitRegion(id: "wb_toggle_gpu", rectPt: gpuRect, clipRectPt: bar, zOrder: 80, role: .toggle, label: "Live GPU Compute Backdrop", isSelected: gpuBackdropEnabled))
        }

        // C. Bottom-Left Zoom + Viewport Culling Telemetry Pill (desktop/iPad widths >= 860pt so it never overlaps dock!)
        if showsZoomPill {
            let zp = zoomPillRect(in: boundsPt)
            ctx.addSoftShadow(zp, radiusPt: 20, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, isLight ? 0.14 : 0.30), occluderOpaque: true, clipPt: boundsPt, layer: .overlay)
            ctx.addLiquidGlass(zp, radiusPt: 20, clipPt: boundsPt, layer: .overlay)

            let zoomBtns: [(id: String, text: String, w: CGFloat, label: String)] = [
                ("wb_zoom_out", "−", 24, "Zoom Out"),
                ("wb_zoom_reset", "\(Int((camera.zoom * 100).rounded()))%", 44, "Reset Zoom 100%"),
                ("wb_zoom_in", "+", 24, "Zoom In"),
                ("wb_fit_all", "Fit", 32, "Fit All to View")
            ]
            var zx = zp.minX + 8
            for zb in zoomBtns {
                let r = CGRect(x: zx, y: zp.midY - 12, width: zb.w, height: 24)
                if hoveredID == zb.id {
                    ctx.addRect(r, radiusPt: 12, fill: hoverFill, clipPt: zp, layer: .overlay)
                }
                let zbY = CGFloat(ctx.centeredTextOriginY(text: zb.text, centerYPt: r.midY, role: .semibold, sizePt: 11, applyTextScale: false))
                drawCenteredLabel(zb.text, in: r, yPt: zbY, role: .semibold, sizePt: 11, color: hudInk, clipPt: zp, vibrancy: gPrim.vibrancy, into: ctx)
                ctx.registerHit(HitRegion(id: zb.id, rectPt: r, clipRectPt: zp, zOrder: 80, role: .button, label: zb.label))
                zx += zb.w + 2
            }
            let cullText = "\(lastVisibleCount)/\(lastTotalCount) vis"
            let cullY = ctx.centeredTextOriginY(text: cullText, centerYPt: zp.midY, role: .mono, sizePt: 10, applyTextScale: false)
            ctx.drawText(cullText, xPt: Float(zx + 6), yPt: cullY, role: .mono, sizePt: 10, color: hudSubInk, maxWidthPt: max(40, zp.maxX - zx - 10), clipPt: zp, layer: .overlay, vibrancy: gSec.vibrancy)
        }

        // D. Bottom-Right Interactive Liquid Glass Minimap (desktop / iPad viewports >= 860pt; frozen transform during drag!)
        if showsMinimap {
            let mm = minimapRect(in: boundsPt)
            ctx.addSoftShadow(mm, radiusPt: 14, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, isLight ? 0.14 : 0.34), occluderOpaque: true, clipPt: boundsPt, layer: .overlay)
            ctx.addLiquidGlass(mm, radiusPt: 14, clipPt: boundsPt, layer: .overlay)
            let inner = mm.insetBy(dx: 8, dy: 8)
            let worldB = frozenMinimapWorldBounds ?? computeBoardWorldBounds()
            lastMinimapWorldBounds = worldB
            let sx = inner.width / max(1, worldB.width)
            let sy = inner.height / max(1, worldB.height)
            let stShapes = state.shapes
            let stepStride = max(1, stShapes.count / 400)
            var idx = 0
            while idx < stShapes.count {
                let s = stShapes[idx]
                idx += stepStride
                guard s.kind != .frame else { continue }
                let rx = inner.minX + (s.frameWorldPt.minX - worldB.minX) * sx
                let ry = inner.minY + (s.frameWorldPt.minY - worldB.minY) * sy
                let rw = max(2.5, s.frameWorldPt.width * sx)
                let rh = max(2.0, s.frameWorldPt.height * sy)
                let sw = Self.swatches[max(0, min(Self.swatches.count - 1, s.colorIndex))].color
                ctx.addRect(CGRect(x: rx, y: ry, width: rw, height: rh), radiusPt: 1.5, fill: SIMD4(sw.x, sw.y, sw.z, 0.72), clipPt: inner, layer: .overlay)
            }
            // Live viewport rectangle
            let vis = camera.visibleWorldRect(viewportPt: boundsPt.size, overscanPt: 0)
            let vx = inner.minX + (vis.minX - worldB.minX) * sx
            let vy = inner.minY + (vis.minY - worldB.minY) * sy
            let vw = max(8, vis.width * sx)
            let vh = max(6, vis.height * sy)
            let vpRect = CGRect(x: vx, y: vy, width: vw, height: vh).intersection(inner)
            if !vpRect.isEmpty {
                let ac = ctx.palette.accent
                ctx.addRect(vpRect, radiusPt: 3, fill: SIMD4(ac.x, ac.y, ac.z, 0.14), border: SIMD4(ac.x, ac.y, ac.z, 0.92), borderWidthPt: 1.25, clipPt: inner, layer: .overlay)
            }
            ctx.registerHit(HitRegion(id: "wb_minimap", rectPt: mm, clipRectPt: boundsPt, zOrder: 80, role: .group, label: "Canvas Minimap"))
        }
    }
}
