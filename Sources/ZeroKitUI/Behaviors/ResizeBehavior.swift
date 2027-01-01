import CoreGraphics
import ZeroKitCore

/// Allocation-free one-axis resize shared by split dividers and table column edges.
///
/// `valuePt` is the size the user chose; `effectivePt` is that size fitted to the space available now. Shrinking a
/// container only lowers `limitPt`, so the chosen size comes back when the container grows again.
public struct ResizeBehavior: Equatable, Sendable {
    public var axis: SplitAxis
    /// The size the user chose, which may exceed `limitPt`. Draw `effectivePt`.
    public var valuePt: CGFloat
    public var minPt: CGFloat
    public var maxPt: CGFloat
    /// Double-clicking the handle restores this size.
    public var defaultPt: CGFloat
    /// Space the container can give right now. It wins over `minPt`, and never changes `valuePt` by itself.
    public var limitPt: CGFloat = .infinity
    public private(set) var isDragging: Bool = false
    private var drag = DragSession(thresholdPt: 0)
    private var valueBeforeDrag: CGFloat = 0
    private var effectiveBeforeDrag: CGFloat = 0

    public init(
        axis: SplitAxis = .horizontal,
        valuePt: CGFloat,
        minPt: CGFloat = 0,
        maxPt: CGFloat = .infinity,
        defaultPt: CGFloat? = nil,
        limitPt: CGFloat = .infinity
    ) {
        self.axis = axis
        self.minPt = max(0, minPt)
        self.maxPt = max(self.minPt, maxPt)
        self.valuePt = max(self.minPt, min(self.maxPt, valuePt))
        self.defaultPt = max(self.minPt, min(self.maxPt, defaultPt ?? valuePt))
        self.limitPt = limitPt
    }

    /// `valuePt` clamped to `minPt...maxPt`, then to `limitPt`.
    public var effectivePt: CGFloat { fitted(valuePt) }

    /// Reachable sizes for `HitRegion.numericRange`, or `nil` when `maxPt` and `limitPt` leave no finite range.
    public var numericRange: ClosedRange<Double>? {
        let upperPt = min(maxPt, limitPt)
        return upperPt.isFinite && upperPt > minPt ? Double(minPt)...Double(upperPt) : nil
    }

    private func fitted(_ sizePt: CGFloat) -> CGFloat { min(limitPt, max(minPt, min(maxPt, sizePt))) }

    /// Starts a drag on `handleRect` (expanded along `axis` by `hitPaddingPt`), or restores `defaultPt` on a double-click.
    public mutating func handlePointerDown(
        at pointPt: CGPoint,
        handleRect: CGRect,
        hitPaddingPt: CGFloat = 0,
        clickCount: Int = 1
    ) -> InteractionResult {
        guard !handleRect.isEmpty else { return .ignored }
        let hit = axis == .horizontal
            ? handleRect.insetBy(dx: -hitPaddingPt, dy: 0)
            : handleRect.insetBy(dx: 0, dy: -hitPaddingPt)
        guard hit.contains(pointPt) else { return .ignored }
        // A repeated pointer-down mid-drag must not replace the value a cancel rolls back to.
        if !isDragging { valueBeforeDrag = valuePt }
        if clickCount >= 2 {
            valuePt = defaultPt
            return finish()
        }
        // The drag itself always continues from the size and point under the pointer now.
        effectiveBeforeDrag = effectivePt
        drag.begin(at: pointPt)
        isDragging = true
        return .began()
    }

    /// Resizes to follow the pointer. Returns `true` when `valuePt` changed.
    @discardableResult
    public mutating func handlePointerDrag(to pointPt: CGPoint) -> Bool {
        guard isDragging else { return false }
        drag.update(to: pointPt)
        let delta = axis == .horizontal ? drag.translation.width : drag.translation.height
        return resize(to: effectiveBeforeDrag + delta, keeping: max(valueBeforeDrag, valuePt))
    }

    /// Ends the drag: a release is `.committed`, a cancel restores the pre-drag `valuePt`, and no drag is `.ignored`.
    @discardableResult
    public mutating func handlePointerUp(cancelled: Bool = false) -> InteractionResult {
        guard isDragging else { return .ignored }
        guard cancelled else { return finish() }
        let changed = finish().valueChanged
        valuePt = valueBeforeDrag
        return .cancelled(valueChanged: changed)
    }

    /// Escape cancels a live drag, focused or not. When focused, the arrows along `axis` resize by `stepPt`
    /// (`largeStepPt` with Shift), each press committing on its own.
    @discardableResult
    public mutating func handleKeyDown(
        _ event: KeyEvent,
        isFocused: Bool,
        stepPt: CGFloat = 12,
        largeStepPt: CGFloat = 48
    ) -> InteractionResult {
        if event.keyCode == 53 { return handlePointerUp(cancelled: true) }
        guard isFocused, !isDragging, event.modifiers.isDisjoint(with: [.command, .control]) else { return .ignored }
        let direction: Int
        switch (CollectionNavigation.direction(forKeyCode: event.keyCode), axis) {
        case (.left, .horizontal), (.up, .vertical): direction = -1
        case (.right, .horizontal), (.down, .vertical): direction = 1
        default: return .ignored
        }
        let step = event.modifiers.contains(.shift) ? largeStepPt : stepPt
        return .committed(valueChanged: stepBy(direction, stepPt: step))
    }

    /// Grows (positive `delta`) or shrinks by whole steps for the keyboard and VoiceOver. Returns `true` when
    /// `valuePt` changed; does nothing during a drag.
    @discardableResult
    public mutating func stepBy(_ delta: Int, stepPt: CGFloat = 12) -> Bool {
        guard !isDragging else { return false }
        return resize(to: effectivePt + CGFloat(delta) * stepPt, keeping: valuePt)
    }

    /// Keeps `chosenPt` whenever it would look the same as `targetPt`, so pressing or pushing outward against the
    /// container, even one that shrinks mid-drag, never replaces a larger choice with the size that happened to fit.
    private mutating func resize(to targetPt: CGFloat, keeping chosenPt: CGFloat) -> Bool {
        guard targetPt.isFinite else { return false }
        let next = fitted(targetPt) == fitted(chosenPt) ? chosenPt : max(minPt, fitted(targetPt))
        defer { valuePt = next }
        return next != valuePt
    }

    private mutating func finish() -> InteractionResult {
        isDragging = false
        drag.end()
        return .committed(valueChanged: valuePt != valueBeforeDrag)
    }
}
