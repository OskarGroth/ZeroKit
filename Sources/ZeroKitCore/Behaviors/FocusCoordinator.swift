import CoreGraphics
import Foundation

/// Where a key moves focus inside a roving group, and whether the host should also activate that item.
public struct FocusKeyResolution: Sendable {
    public let region: HitRegion
    /// `true` for tabs and radio buttons, whose selection follows focus.
    public let activates: Bool
}

/// Single canonical keyboard-focus, roving-group, and typeahead resolver shared identically across
/// `ZeroKitMac` (`ZeroKitCanvasView`), `ZeroKitIOS` (`ZeroKitIOSCanvasView`), `ZeroKitTestKit`
/// (`TestHarness`), and `ZeroKitAgentInspect`.
///
/// Guarantees that what passes headless contract tests and `--agent-inspect` behaves identically for
/// live macOS and iOS/iPadOS keyboard users:
/// - Canonical focusable `AXRole` + clipped-geometry eligibility
/// - Roving focus groups (`HitRegion.focusGroupID`): Tab enters a group at its selected/active item
///   and leaves to the next control; Arrow keys rove inside the group while skipping disabled items
/// - Right-to-left arrow flipping and buffered prefix typeahead inside focus groups (`resolveKey`)
/// - Modal Z-order trapping (`minZOrder`)
public enum FocusCoordinator {
    /// Canonical interactive roles eligible for keyboard Tab focus.
    public static func isFocusableRole(_ role: AXRole) -> Bool {
        switch role {
        case .button, .toggle, .toggleChip, .tab, .radioButton, .pageDot,
             .disclosure, .slider, .popUpButton, .textField, .textArea,
             .searchField, .menuItem, .link:
            return true
        default:
            return false
        }
    }

    /// Returns `true` when `region` is eligible for keyboard focus under optional modal `minZOrder`.
    public static func isFocusable(
        _ region: HitRegion,
        minZOrder: Int? = nil,
        requireVisibleGeometry: Bool = true
    ) -> Bool {
        guard region.isEnabled && region.isInteractive else { return false }
        if let minZ = minZOrder, region.zOrder < minZ { return false }
        guard isFocusableRole(region.role) else { return false }
        if requireVisibleGeometry {
            let rawBounds = region.screenBoundingRectPt
            let eff = region.clipRectPt.map { rawBounds.intersection($0) } ?? rawBounds
            guard !eff.isNull && eff.width >= 6 && eff.height >= 6 else { return false }
        }
        return true
    }

    /// Returns all focusable regions in `scene` respecting optional modal `minZOrder`.
    public static func focusableRegions(
        in scene: RenderScene,
        minZOrder: Int? = nil,
        requireVisibleGeometry: Bool = true
    ) -> [HitRegion] {
        scene.hitRegions.filter {
            isFocusable($0, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry)
        }
    }

    /// Collapses roving focus groups (`focusGroupID != nil`) into a single Tab stop per group
    /// (preferring the currently focused item if inside that group, otherwise the selected item,
    /// otherwise the first enabled item in that group).
    public static func tabStops(
        in scene: RenderScene,
        currentID: String? = nil,
        minZOrder: Int? = nil,
        requireVisibleGeometry: Bool = true
    ) -> [HitRegion] {
        let eligible = focusableRegions(in: scene, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry)
        var groupMembers: [String: [HitRegion]] = [:]
        for r in eligible {
            if let fg = r.focusGroupID, !fg.isEmpty {
                groupMembers[fg, default: []].append(r)
            }
        }
        var emittedGroups = Set<String>()
        var stops: [HitRegion] = []
        stops.reserveCapacity(eligible.count)
        for r in eligible {
            guard let fg = r.focusGroupID, !fg.isEmpty else {
                stops.append(r)
                continue
            }
            guard emittedGroups.insert(fg).inserted else { continue }
            let members = groupMembers[fg] ?? [r]
            if let cur = currentID, let curMember = members.first(where: { $0.id == cur }) {
                stops.append(curMember)
            } else if let selectedMember = members.first(where: { $0.isSelected }) {
                stops.append(selectedMember)
            } else if let firstMember = members.first {
                stops.append(firstMember)
            }
        }
        return stops
    }

    /// Computes the next Tab / Shift+Tab target ID using roving focus groups and modal Z-order gating.
    public static func nextTabFocus(
        in scene: RenderScene,
        currentID: String?,
        backward: Bool = false,
        minZOrder: Int? = nil,
        requireVisibleGeometry: Bool = true
    ) -> String? {
        let stops = tabStops(
            in: scene,
            currentID: currentID,
            minZOrder: minZOrder,
            requireVisibleGeometry: requireVisibleGeometry
        )
        guard !stops.isEmpty else { return nil }
        if let cur = currentID, let idx = stops.firstIndex(where: { $0.id == cur }) {
            let nextIdx = backward
                ? (idx - 1 + stops.count) % stops.count
                : (idx + 1) % stops.count
            return stops[nextIdx].id
        }
        return (backward ? stops.last : stops.first)?.id
    }

    /// Members of the multi-item roving group containing `id`, and the index of `id` among them.
    private static func focusGroup(
        containing id: String,
        in scene: RenderScene,
        minZOrder: Int?,
        requireVisibleGeometry: Bool
    ) -> (id: String, members: [HitRegion], index: Int)? {
        guard let group = scene.hitRegions.first(where: {
            $0.id == id && isFocusable($0, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry)
        })?.focusGroupID, !group.isEmpty else { return nil }
        let members = scene.hitRegions.filter {
            $0.focusGroupID == group && isFocusable($0, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry)
        }
        guard members.count > 1, let index = members.firstIndex(where: { $0.id == id }) else { return nil }
        return (group, members, index)
    }

    /// Resolves a key pressed while `focusedID` sits in a roving `focusGroupID`: arrows loop (Left/Right flip when
    /// `isRTL`), Home/End jump to the ends, and printable keys feed `typeahead` using the caller's clock.
    ///
    /// Returns `nil` when the key is not for the group, so the host can keep dispatching it.
    public static func resolveKey(
        _ event: KeyEvent,
        in scene: RenderScene,
        focusedID: String,
        typeahead: inout TypeaheadState,
        now: Double,
        isRTL: Bool = false,
        minZOrder: Int? = nil,
        requireVisibleGeometry: Bool = true
    ) -> FocusKeyResolution? {
        guard let group = focusGroup(
            containing: focusedID, in: scene, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry
        ) else { return nil }
        let members = group.members
        let target: Int?
        if let direction = CollectionNavigation.direction(forKeyCode: event.keyCode, isRTL: isRTL) {
            guard !direction.isPage else { return nil }
            typeahead.reset()
            target = CollectionNavigation.listIndex(from: group.index, moving: direction, count: members.count, loop: true)
        } else {
            target = typeahead.handleKey(
                event, now: now, scope: group.id, count: members.count, currentIndex: group.index,
                labelAt: { members[$0].label }
            )
        }
        guard let target else { return nil }
        let region = members[target]
        let selectionFollowsFocus = region.role == .radioButton || region.role == .tab
        return FocusKeyResolution(region: region, activates: selectionFollowsFocus && target != group.index)
    }

    /// Moves focus by `delta` (`-1` or `+1`) inside the roving `focusGroupID` owning `currentID`.
    /// Returns `nil` when `currentID` is not inside a multi-item focus group.
    public static func moveWithinFocusGroup(
        in scene: RenderScene,
        currentID: String,
        delta: Int,
        loop: Bool = true,
        minZOrder: Int? = nil,
        requireVisibleGeometry: Bool = true
    ) -> HitRegion? {
        guard let (_, members, idx) = focusGroup(
            containing: currentID, in: scene, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry
        ) else { return nil }
        let nextIdx: Int
        if loop {
            nextIdx = ((idx + delta) % members.count + members.count) % members.count
        } else {
            nextIdx = max(0, min(members.count - 1, idx + delta))
        }
        return members[nextIdx]
    }

    /// Jumps to the first (`toEnd == false`) or last (`toEnd == true`) enabled member of `currentID`'s focus group.
    public static func edgeOfFocusGroup(
        in scene: RenderScene,
        currentID: String,
        toEnd: Bool,
        minZOrder: Int? = nil,
        requireVisibleGeometry: Bool = true
    ) -> HitRegion? {
        guard let (_, members, _) = focusGroup(
            containing: currentID, in: scene, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry
        ) else { return nil }
        return toEnd ? members.last : members.first
    }

    /// Case-insensitive prefix typeahead inside `focusGroupID` (wrapping around `afterID`).
    public static func typeaheadMatch(
        in scene: RenderScene,
        prefix: String,
        focusGroupID: String,
        afterID: String? = nil,
        minZOrder: Int? = nil,
        requireVisibleGeometry: Bool = true
    ) -> HitRegion? {
        let members = focusableRegions(in: scene, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry)
            .filter { $0.focusGroupID == focusGroupID }
        let start = afterID.flatMap { id in members.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        return TypeaheadState.firstIndex(
            withPrefix: prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            count: members.count, from: start, labelAt: { members[$0].label }
        ).map { members[$0] }
    }
}
