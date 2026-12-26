import CoreGraphics
import Foundation

/// Orientation of a `ZeroKitSplitLayout`.
/// Compatibility aliases for split layout types.
public typealias ZeroKitSplitAxis = SplitAxis
public typealias ZeroKitSplitFrames = SplitFrames
public typealias ZeroKitSplitLayout = SplitLayout

public enum SplitAxis: Equatable, Sendable {
    case horizontal // leading (left) | trailing (right)
    case vertical   // leading (top)  | trailing (bottom)
}

/// Resolved geometry produced by `ZeroKitSplitLayout.resolve(in:)`.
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
/// clamped drag resizing, and double-click snap-to-default — zero AppKit/UIKit/SwiftUI required.
public struct SplitLayout: Sendable {
    public var axis: ZeroKitSplitAxis
    public var defaultLeadingPt: CGFloat
    public var minLeadingPt: CGFloat
    public var maxLeadingPt: CGFloat
    public var minTrailingPt: CGFloat
    public var dividerThicknessPt: CGFloat
    public var dividerHitSlopPt: CGFloat
    public var isCollapsed: Bool = false {
        didSet {
            if isCollapsed != oldValue {
                collapseSpring.target = isCollapsed ? 0 : 1
                if isCollapsed {
                    isDraggingDivider = false
                }
            }
        }
    }

    public private(set) var leadingPt: CGFloat
    public private(set) var isDraggingDivider: Bool = false
    private var dragStartCoord: CGFloat = 0
    private var dragStartLeadingPt: CGFloat = 0
    private var collapseSpring: Spring1D
    private var lastDividerHitRect: CGRect = .zero
    private var lastContainerSpan: CGFloat = 0

    public init(
        axis: ZeroKitSplitAxis = .horizontal,
        initialLeadingPt: CGFloat = 260,
        minLeadingPt: CGFloat = 160,
        maxLeadingPt: CGFloat = 520,
        minTrailingPt: CGFloat = 200,
        dividerThicknessPt: CGFloat = 1.0,
        dividerHitSlopPt: CGFloat = 5.0
    ) {
        self.axis = axis
        let clampedInit = max(minLeadingPt, min(maxLeadingPt, initialLeadingPt))
        self.defaultLeadingPt = clampedInit
        self.leadingPt = clampedInit
        self.minLeadingPt = max(0, minLeadingPt)
        self.maxLeadingPt = max(minLeadingPt, maxLeadingPt)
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

    private func clampedLeading(for span: CGFloat) -> CGFloat {
        let maxAllowed = max(minLeadingPt, min(maxLeadingPt, span - minTrailingPt - dividerThicknessPt))
        return max(minLeadingPt, min(maxAllowed, leadingPt))
    }

    public mutating func setLeadingPt(_ value: CGFloat) {
        leadingPt = max(minLeadingPt, min(maxLeadingPt, value))
    }

    public mutating func setCollapsed(_ collapsed: Bool, animated: Bool = true) {
        isCollapsed = collapsed
        if !animated {
            collapseSpring.snap(to: collapsed ? 0 : 1)
        }
    }

    /// Resolves leading, trailing, visual divider hairline, and generous hit-target rects inside `bounds`.
    public mutating func resolve(in bounds: CGRect) -> ZeroKitSplitFrames {
        let span = (axis == .horizontal) ? bounds.width : bounds.height
        lastContainerSpan = max(1, span)
        let targetLead = clampedLeading(for: span)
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
        return ZeroKitSplitFrames(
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
        guard !isCollapsed, !lastDividerHitRect.isEmpty, lastDividerHitRect.contains(pointPt) else { return false }
        if clickCount >= 2 {
            leadingPt = defaultLeadingPt
            isDraggingDivider = false
            return true
        }
        isDraggingDivider = true
        dragStartCoord = (axis == .horizontal) ? pointPt.x : pointPt.y
        dragStartLeadingPt = clampedLeading(for: lastContainerSpan)
        return true
    }

    public mutating func handlePointerDrag(to pointPt: CGPoint) {
        guard isDraggingDivider else { return }
        let cur = (axis == .horizontal) ? pointPt.x : pointPt.y
        let next = dragStartLeadingPt + (cur - dragStartCoord)
        let maxAllowed = max(minLeadingPt, min(maxLeadingPt, lastContainerSpan - minTrailingPt - dividerThicknessPt))
        leadingPt = max(minLeadingPt, min(maxAllowed, next))
    }

    public mutating func handlePointerUp() {
        isDraggingDivider = false
    }
}
