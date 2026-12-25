import CoreGraphics
import Foundation

/// Preferred anchor edge for `ZeroKitOverlayManager.anchoredPopoverRect(...)`.
public enum ZeroKitPopoverEdge: Equatable, Sendable {
    case bottom
    case top
    case trailing
    case leading
}

/// Kind of overlay managed by `ZeroKitOverlayManager`.
public enum ZeroKitOverlayKind: Equatable, Sendable {
    case modal
    case sheet
    case popover
    case dialog
    case toast
}

/// Resolved geometry for an anchored popover including the final edge after auto-flipping
/// and the arrow tip point along the popover edge.
public struct ZeroKitPopoverPlacement: Equatable, Sendable {
    public var rectPt: CGRect
    public var resolvedEdge: ZeroKitPopoverEdge
    public var arrowTipPt: CGPoint

    public init(rectPt: CGRect, resolvedEdge: ZeroKitPopoverEdge, arrowTipPt: CGPoint) {
        self.rectPt = rectPt
        self.resolvedEdge = resolvedEdge
        self.arrowTipPt = arrowTipPt
    }
}

/// Individual entry on a `ZeroKitOverlayManager` stack.
public struct ZeroKitOverlayEntry: Sendable {
    public let id: String
    public let kind: ZeroKitOverlayKind
    /// Base Z-order reserved for this overlay (content should render at `>= baseZOrder`).
    public let baseZOrder: Int
    /// Whether clicking outside `contentRectPt` dismisses this overlay.
    public var dismissOnClickOutside: Bool
    /// Whether pressing Escape dismisses this overlay.
    public var dismissOnEscape: Bool
    /// Whether this overlay traps modal hit-testing and VoiceOver focus (`activeModalMinZOrder`).
    public var trapsFocus: Bool
    /// Latest rendered bounding rect of the overlay's interactive content (updated each frame).
    public var contentRectPt: CGRect
    /// Keyboard/VoiceOver focus ID saved when this overlay opened so focus restores cleanly on close.
    public var savedFocusID: String?
    /// 120 Hz open/dismiss progress spring (`0 = hidden`, `1 = fully presented`).
    public var presentationSpring: Spring1D
    /// True once `dismiss(...)` has started an exit transition.
    public var isDismissing: Bool

    public var progress: Float { max(0, min(1, presentationSpring.position)) }

    public init(
        id: String,
        kind: ZeroKitOverlayKind,
        baseZOrder: Int,
        dismissOnClickOutside: Bool,
        dismissOnEscape: Bool,
        trapsFocus: Bool,
        contentRectPt: CGRect = .zero,
        savedFocusID: String? = nil,
        animated: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.baseZOrder = baseZOrder
        self.dismissOnClickOutside = dismissOnClickOutside
        self.dismissOnEscape = dismissOnEscape
        self.trapsFocus = trapsFocus
        self.contentRectPt = contentRectPt
        self.savedFocusID = savedFocusID
        self.presentationSpring = Spring1D.apple(response: 0.22, dampingFraction: 0.88, initial: animated ? 0 : 1)
        if animated {
            self.presentationSpring.animate(to: 1)
        }
        self.isDismissing = false
    }
}

/// Platform-pure headless overlay/modal/popover/sheet lifecycle manager.
///
/// Owns the universal OS interaction mechanics while leaving 100% of visual styling to the app:
/// - Monotonic Z-order stacking (`baseModalZOrder = 2000`, stride `+200` per stacked overlay)
/// - `activeModalMinZOrder` calculation for `ZeroKitCanvasView` & VoiceOver modal trapping
/// - Click-outside dismissal (consuming the click so background controls never ghost-click)
/// - Escape key dismissal + automatic keyboard/VoiceOver focus save & restore
/// - Viewport-clamped auto-flipping anchored popover placement
/// - 120 Hz spring presentation/dismissal settling cleanly to 0 Hz idle
public struct ZeroKitOverlayManager: Sendable {
    public static let baseModalZOrder: Int = 2000
    public static let zOrderStride: Int = 200

    public private(set) var stack: [ZeroKitOverlayEntry] = []

    public init() {}

    /// True if any overlay is currently presented or animating out.
    public var hasAnyOverlay: Bool { !stack.isEmpty }

    /// True if any non-dismissing focus-trapping overlay (modal/sheet/dialog/popover) is active.
    public var hasActiveModal: Bool {
        stack.contains { !$0.isDismissing && $0.trapsFocus }
    }

    /// Top-most active (non-dismissing) overlay, if any.
    public var topActive: ZeroKitOverlayEntry? {
        stack.last(where: { !$0.isDismissing })
    }

    /// Top-most active focus-trapping modal overlay (modal, sheet, dialog, popover), if any.
    public var topModal: ZeroKitOverlayEntry? {
        stack.last(where: { !$0.isDismissing && $0.trapsFocus })
    }

    /// Minimum `zOrder` to return from `ZeroKitPageController.modalMinZOrder` so hit-testing and
    /// VoiceOver trap strictly inside the topmost modal overlay.
    public var activeModalMinZOrder: Int? {
        stack.last(where: { !$0.isDismissing && $0.trapsFocus })?.baseZOrder
    }

    public func contains(id: String) -> Bool {
        stack.contains { $0.id == id && !$0.isDismissing }
    }

    public func entry(id: String) -> ZeroKitOverlayEntry? {
        stack.last(where: { $0.id == id })
    }

    /// Presents a new overlay (or brings an existing one with the same `id` back to active).
    @discardableResult
    public mutating func present(
        id: String,
        kind: ZeroKitOverlayKind,
        savedFocusID: String? = nil,
        dismissOnClickOutside: Bool? = nil,
        dismissOnEscape: Bool? = nil,
        trapsFocus: Bool? = nil,
        animated: Bool = true
    ) -> ZeroKitOverlayEntry {
        if let idx = stack.firstIndex(where: { $0.id == id }) {
            let existing = stack.remove(at: idx)
            let nextZ = (stack.map(\.baseZOrder).max() ?? (Self.baseModalZOrder - Self.zOrderStride)) + Self.zOrderStride
            var refreshed = ZeroKitOverlayEntry(
                id: existing.id,
                kind: kind,
                baseZOrder: nextZ,
                dismissOnClickOutside: dismissOnClickOutside ?? existing.dismissOnClickOutside,
                dismissOnEscape: dismissOnEscape ?? existing.dismissOnEscape,
                trapsFocus: trapsFocus ?? existing.trapsFocus,
                contentRectPt: existing.contentRectPt,
                savedFocusID: savedFocusID ?? existing.savedFocusID,
                animated: animated
            )
            if animated {
                refreshed.presentationSpring = existing.presentationSpring
                refreshed.presentationSpring.animate(to: 1)
            }
            stack.append(refreshed)
            return refreshed
        }
        let nextZ = (stack.map(\.baseZOrder).max() ?? (Self.baseModalZOrder - Self.zOrderStride)) + Self.zOrderStride
        let defaultOutside: Bool = (kind == .popover || kind == .modal || kind == .sheet)
        let defaultEscape: Bool = (kind != .toast)
        let defaultTraps: Bool = (kind != .toast)
        let entry = ZeroKitOverlayEntry(
            id: id,
            kind: kind,
            baseZOrder: nextZ,
            dismissOnClickOutside: dismissOnClickOutside ?? defaultOutside,
            dismissOnEscape: dismissOnEscape ?? defaultEscape,
            trapsFocus: trapsFocus ?? defaultTraps,
            savedFocusID: savedFocusID,
            animated: animated
        )
        stack.append(entry)
        return entry
    }

    /// Updates the rendered content bounds for click-outside hit testing.
    public mutating func updateContentRect(id: String, rectPt: CGRect) {
        guard let idx = stack.lastIndex(where: { $0.id == id }) else { return }
        stack[idx].contentRectPt = rectPt
    }

    /// Dismisses an overlay by `id`, returning the saved focus ID ONLY if this was the topmost active focus-trapping overlay.
    /// If an underlying modal is dismissed beneath an upper modal, the upper modal inherits its saved focus ID so the
    /// restoration chain never dangles onto destroyed UI.
    @discardableResult
    public mutating func dismiss(id: String, animated: Bool = true) -> String? {
        guard let idx = stack.lastIndex(where: { $0.id == id }) else { return nil }
        let topModalIdx = stack.lastIndex(where: { !$0.isDismissing && $0.trapsFocus })
        let restoredFocus = (idx == topModalIdx) ? stack[idx].savedFocusID : nil
        if stack[idx].trapsFocus, idx != topModalIdx,
           let nextAboveIdx = ((idx + 1)..<stack.count).first(where: { !stack[$0].isDismissing && stack[$0].trapsFocus }) {
            stack[nextAboveIdx].savedFocusID = stack[idx].savedFocusID
        }
        if animated {
            stack[idx].isDismissing = true
            stack[idx].presentationSpring.animate(to: 0)
        } else {
            stack.remove(at: idx)
        }
        return restoredFocus
    }

    /// Dismisses the topmost active overlay, returning its `(id, savedFocusID)` if one was dismissed.
    @discardableResult
    public mutating func dismissTop(animated: Bool = true) -> (id: String, restoredFocusID: String?)? {
        guard let top = topActive else { return nil }
        let focus = dismiss(id: top.id, animated: animated)
        return (top.id, focus)
    }

    /// Dismisses all overlays cleanly.
    public mutating func dismissAll(animated: Bool = false) {
        if animated {
            for i in stack.indices {
                stack[i].isDismissing = true
                stack[i].presentationSpring.animate(to: 0)
            }
        } else {
            stack.removeAll(keepingCapacity: true)
        }
    }

    /// Handles a pointer-down at `pointPt`.
    /// If a focus-trapping overlay is open and the click lands *outside* its `contentRectPt`:
    /// - Dismisses the overlay if `dismissOnClickOutside == true`
    /// - Returns `consumed = true` so background controls never receive a ghost click.
    public mutating func handlePointerDown(at pointPt: CGPoint, animated: Bool = true) -> (consumed: Bool, dismissedID: String?, restoredFocusID: String?) {
        // Target the topmost active focus-trapping overlay so transient non-modal toasts never block modal click-outside.
        guard let top = stack.last(where: { !$0.isDismissing && $0.trapsFocus }) else {
            return (false, nil, nil)
        }
        if !top.contentRectPt.isEmpty && top.contentRectPt.contains(pointPt) {
            return (false, nil, nil)
        }
        if top.dismissOnClickOutside {
            let focus = dismiss(id: top.id, animated: animated)
            return (true, top.id, focus)
        }
        return (true, nil, nil)
    }

    /// Handles Escape key press without ever crossing a protected modal boundary (`trapsFocus && !dismissOnEscape`).
    public mutating func handleEscape(animated: Bool = true) -> (handled: Bool, dismissedID: String?, restoredFocusID: String?) {
        for entry in stack.reversed() where !entry.isDismissing {
            if entry.dismissOnEscape {
                let focus = dismiss(id: entry.id, animated: animated)
                return (true, entry.id, focus)
            }
            if entry.trapsFocus {
                // Protected modal consumes Escape and shields lower overlays from dismissal.
                return (true, nil, nil)
            }
        }
        return (false, nil, nil)
    }

    /// Steps all overlay presentation springs at 120 Hz, removing fully dismissed entries.
    /// Returns `true` if any overlay is still animating.
    @discardableResult
    public mutating func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var anyActive = false
        var i = 0
        while i < stack.count {
            if reduceMotion {
                let target: Float = stack[i].isDismissing ? 0 : 1
                stack[i].presentationSpring.snap(to: target)
            } else {
                if stack[i].presentationSpring.step(dt: dt) {
                    anyActive = true
                }
            }
            if stack[i].isDismissing && stack[i].presentationSpring.position <= 0.01 {
                stack.remove(at: i)
            } else {
                i += 1
            }
        }
        return anyActive
    }

    /// Computes a viewport-clamped, auto-flipping anchored popover rect with arrow tip position.
    public static func anchoredPopoverRect(
        anchor: CGRect,
        size: CGSize,
        viewport: CGSize,
        preferredEdge: ZeroKitPopoverEdge = .bottom,
        gapPt: CGFloat = 8,
        edgeInsetPt: CGFloat = 12
    ) -> ZeroKitPopoverPlacement {
        let vpW = max(size.width + edgeInsetPt * 2, viewport.width)
        let vpH = max(size.height + edgeInsetPt * 2, viewport.height)

        func candidateRect(for edge: ZeroKitPopoverEdge) -> CGRect {
            switch edge {
            case .bottom:
                let x = max(edgeInsetPt, min(vpW - size.width - edgeInsetPt, anchor.midX - size.width * 0.5))
                return CGRect(x: x, y: anchor.maxY + gapPt, width: size.width, height: size.height)
            case .top:
                let x = max(edgeInsetPt, min(vpW - size.width - edgeInsetPt, anchor.midX - size.width * 0.5))
                return CGRect(x: x, y: anchor.minY - gapPt - size.height, width: size.width, height: size.height)
            case .trailing:
                let y = max(edgeInsetPt, min(vpH - size.height - edgeInsetPt, anchor.midY - size.height * 0.5))
                return CGRect(x: anchor.maxX + gapPt, y: y, width: size.width, height: size.height)
            case .leading:
                let y = max(edgeInsetPt, min(vpH - size.height - edgeInsetPt, anchor.midY - size.height * 0.5))
                return CGRect(x: anchor.minX - gapPt - size.width, y: y, width: size.width, height: size.height)
            }
        }

        func fits(_ r: CGRect, edge: ZeroKitPopoverEdge) -> Bool {
            switch edge {
            case .bottom: return r.maxY <= viewport.height - edgeInsetPt
            case .top: return r.minY >= edgeInsetPt
            case .trailing: return r.maxX <= viewport.width - edgeInsetPt
            case .leading: return r.minX >= edgeInsetPt
            }
        }

        let order: [ZeroKitPopoverEdge] = switch preferredEdge {
        case .bottom: [.bottom, .top, .trailing, .leading]
        case .top: [.top, .bottom, .trailing, .leading]
        case .trailing: [.trailing, .leading, .bottom, .top]
        case .leading: [.leading, .trailing, .bottom, .top]
        }

        var chosenEdge = preferredEdge
        var chosenRect = candidateRect(for: preferredEdge)
        for edge in order {
            let cand = candidateRect(for: edge)
            if fits(cand, edge: edge) {
                chosenEdge = edge
                chosenRect = cand
                break
            }
        }

        // Final clamp strictly inside viewport safe margins
        chosenRect.origin.x = max(edgeInsetPt, min(max(edgeInsetPt, viewport.width - size.width - edgeInsetPt), chosenRect.origin.x))
        chosenRect.origin.y = max(edgeInsetPt, min(max(edgeInsetPt, viewport.height - size.height - edgeInsetPt), chosenRect.origin.y))

        let arrowTip: CGPoint = switch chosenEdge {
        case .bottom:
            CGPoint(x: max(chosenRect.minX + 14, min(chosenRect.maxX - 14, anchor.midX)), y: chosenRect.minY)
        case .top:
            CGPoint(x: max(chosenRect.minX + 14, min(chosenRect.maxX - 14, anchor.midX)), y: chosenRect.maxY)
        case .trailing:
            CGPoint(x: chosenRect.minX, y: max(chosenRect.minY + 14, min(chosenRect.maxY - 14, anchor.midY)))
        case .leading:
            CGPoint(x: chosenRect.maxX, y: max(chosenRect.minY + 14, min(chosenRect.maxY - 14, anchor.midY)))
        }

        return ZeroKitPopoverPlacement(rectPt: chosenRect, resolvedEdge: chosenEdge, arrowTipPt: arrowTip)
    }
}
