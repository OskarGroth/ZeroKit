import CoreGraphics
import Foundation

/// Orientation of a `SplitLayout`.
/// Compatibility aliases for split layout types.

public enum SplitAxis: Equatable, Sendable {
    case horizontal // leading (left) | trailing (right)
    case vertical   // leading (top)  | trailing (bottom)
}

/// Resolved geometry produced by `SplitLayout.resolve(in:)`.
public struct SplitFrames: Equatable, Sendable {
    public let leadingRect: CGRect
    public let trailingRect: CGRect
    public let dividerLineRect: CGRect
    public let dividerHitRect: CGRect
    public let effectiveLeadingExtentPt: CGFloat

    public init(
        leadingRect: CGRect,
        trailingRect: CGRect,
        dividerLineRect: CGRect,
        dividerHitRect: CGRect,
        effectiveLeadingExtentPt: CGFloat
    ) {
        self.leadingRect = leadingRect
        self.trailingRect = trailingRect
        self.dividerLineRect = dividerLineRect
        self.dividerHitRect = dividerHitRect
        self.effectiveLeadingExtentPt = effectiveLeadingExtentPt
    }
}

/// Headless, pure-`ZeroKitCore` resizable split-pane controller with 120 Hz collapsible spring,
/// clamped drag resizing, double-click snap-to-default, and cancel rollback (`ResizeBehavior`) — zero AppKit/UIKit/SwiftUI required.
public struct SplitLayout: Sendable {
    public var axis: SplitAxis {
        get { resize.axis }
        set { resize.axis = newValue }
    }
    public var defaultLeadingPt: CGFloat {
        get { resize.defaultPt }
        set { resize.defaultPt = newValue }
    }
    public var minLeadingPt: CGFloat {
        get { resize.minPt }
        set { resize.minPt = newValue }
    }
    public var maxLeadingPt: CGFloat {
        get { resize.maxPt }
        set { resize.maxPt = newValue }
    }
    public var minTrailingPt: CGFloat
    public var dividerThicknessPt: CGFloat
    public var dividerHitSlopPt: CGFloat
    public var isCollapsed: Bool = false {
        didSet {
            if isCollapsed != oldValue {
                collapseSpring.target = isCollapsed ? 0 : 1
                if isCollapsed {
                    resize.handlePointerUp(cancelled: true)
                }
            }
        }
    }

    /// The extent the user chose. It survives a container too small to show it; `resolve(in:)` returns the fitted extent.
    public var leadingPt: CGFloat { resize.valuePt }
    public var isDraggingDivider: Bool { resize.isDragging }
    /// Extents the divider can reach in the last resolved container, for `HitRegion.numericRange`.
    public var numericRange: ClosedRange<Double>? { resize.numericRange }
    private var resize: ResizeBehavior
    private var collapseSpring: Spring1D
    private var lastDividerHitRect: CGRect = .zero

    public init(
        axis: SplitAxis = .horizontal,
        initialLeadingPt: CGFloat = 260,
        minLeadingPt: CGFloat = 160,
        maxLeadingPt: CGFloat = 520,
        minTrailingPt: CGFloat = 200,
        dividerThicknessPt: CGFloat = 1.0,
        dividerHitSlopPt: CGFloat = 5.0
    ) {
        self.resize = ResizeBehavior(axis: axis, valuePt: initialLeadingPt, minPt: minLeadingPt, maxPt: maxLeadingPt)
        self.minTrailingPt = max(0, minTrailingPt)
        self.dividerThicknessPt = max(0.5, dividerThicknessPt)
        self.dividerHitSlopPt = max(2.0, dividerHitSlopPt)
        self.collapseSpring = Spring1D.apple(response: 0.24, dampingFraction: 0.90, initial: 1.0, epsilon: 0.004)
    }

    @discardableResult
    public mutating func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        if reduceMotion {
            collapseSpring.snap(to: collapseSpring.target)
            return false
        }
        return collapseSpring.step(dt: dt)
    }

    public mutating func setLeadingPt(_ value: CGFloat) {
        resize.valuePt = max(minLeadingPt, min(maxLeadingPt, value))
    }

    public mutating func setCollapsed(_ collapsed: Bool, animated: Bool = true) {
        isCollapsed = collapsed
        if !animated {
            collapseSpring.snap(to: collapsed ? 0 : 1)
        }
    }

    /// Resolves leading, trailing, visual divider hairline, and generous hit-target rects inside `bounds`.
    public mutating func resolve(in bounds: CGRect) -> SplitFrames {
        let span = (axis == .horizontal) ? bounds.width : bounds.height
        // `minLeadingPt` outranks `minTrailingPt` when the container cannot fit both.
        resize.limitPt = max(minLeadingPt, max(1, span) - minTrailingPt - dividerThicknessPt)
        let targetLead = resize.effectivePt
        let openFactor = CGFloat(max(0, min(1, collapseSpring.position)))
        let effLead = min(span, targetLead * openFactor)

        let leadR: CGRect
        let divLineR: CGRect
        let divHitR: CGRect
        let trailR: CGRect

        if axis == .horizontal {
            let divW = openFactor > 0.02 ? dividerThicknessPt : 0
            leadR = CGRect(x: bounds.minX, y: bounds.minY, width: effLead, height: bounds.height)
            divLineR = CGRect(x: bounds.minX + effLead, y: bounds.minY, width: divW, height: bounds.height)
            divHitR = openFactor > 0.05
                ? CGRect(x: divLineR.midX - dividerHitSlopPt, y: bounds.minY, width: dividerHitSlopPt * 2, height: bounds.height)
                : .zero
            let trailX = bounds.minX + effLead + divW
            trailR = CGRect(x: trailX, y: bounds.minY, width: max(0, bounds.maxX - trailX), height: bounds.height)
        } else {
            let divH = openFactor > 0.02 ? dividerThicknessPt : 0
            leadR = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: effLead)
            divLineR = CGRect(x: bounds.minX, y: bounds.minY + effLead, width: bounds.width, height: divH)
            divHitR = openFactor > 0.05
                ? CGRect(x: bounds.minX, y: divLineR.midY - dividerHitSlopPt, width: bounds.width, height: dividerHitSlopPt * 2)
                : .zero
            let trailY = bounds.minY + effLead + divH
            trailR = CGRect(x: bounds.minX, y: trailY, width: bounds.width, height: max(0, bounds.maxY - trailY))
        }

        lastDividerHitRect = divHitR
        return SplitFrames(
            leadingRect: leadR,
            trailingRect: trailR,
            dividerLineRect: divLineR,
            dividerHitRect: divHitR,
            effectiveLeadingExtentPt: effLead
        )
    }

    /// Starts dragging the divider (or snaps back to `defaultLeadingPt` on double-click). Returns `true` if claimed.
    @discardableResult
    public mutating func handlePointerDown(at pointPt: CGPoint, clickCount: Int = 1) -> Bool {
        guard !isCollapsed else { return false }
        return resize.handlePointerDown(at: pointPt, handleRect: lastDividerHitRect, clickCount: clickCount).handled
    }

    public mutating func handlePointerDrag(to pointPt: CGPoint) {
        resize.handlePointerDrag(to: pointPt)
    }

    /// Ends the divider drag. `cancelled` (Escape, interruption) restores the pre-drag extent.
    @discardableResult
    public mutating func handlePointerUp(cancelled: Bool = false) -> InteractionResult {
        resize.handlePointerUp(cancelled: cancelled)
    }

    /// Escape cancels a live divider drag, focused or not. When focused, the arrows along `axis` move the divider
    /// (further with Shift).
    @discardableResult
    public mutating func handleKeyDown(_ event: KeyEvent, isFocused: Bool) -> InteractionResult {
        resize.handleKeyDown(event, isFocused: isFocused && !isCollapsed)
    }

    /// Moves the divider by whole steps for VoiceOver. Returns `true` when `leadingPt` changed.
    @discardableResult
    public mutating func stepBy(_ delta: Int) -> Bool {
        !isCollapsed && resize.stepBy(delta)
    }
}
