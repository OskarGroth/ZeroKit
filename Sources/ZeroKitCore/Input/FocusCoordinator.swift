import CoreGraphics
import Foundation

/// Single canonical keyboard-focus, roving-group, and typeahead resolver shared identically across
/// `ZeroKitMac` (`ZeroKitCanvasView`), `ZeroKitIOS` (`ZeroKitIOSCanvasView`), `ZeroKitTestKit`
/// (`ZeroKitTestHarness`), and `ZeroKitAgentInspect`.
///
/// Guarantees that what passes headless contract tests and `--agent-inspect` behaves identically for
/// live macOS and iOS/iPadOS keyboard users:
/// - Canonical focusable `AXRole` + clipped-geometry eligibility
/// - Roving focus groups (`HitRegion.focusGroupID`): Tab enters a group at its selected/active item
///   and leaves to the next control; Arrow keys rove inside the group while skipping disabled items
/// - Case-insensitive prefix typeahead inside focus groups and menus
/// - Modal Z-order trapping (`minZOrder`)
/// Compatibility alias for `FocusCoordinator`.
public typealias ZeroKitFocusCoordinator = FocusCoordinator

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
        let eligible = focusableRegions(in: scene, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry)
        guard let cur = eligible.first(where: { $0.id == currentID }),
              let fg = cur.focusGroupID, !fg.isEmpty else {
            return nil
        }
        let members = eligible.filter { $0.focusGroupID == fg }
        guard members.count > 1, let idx = members.firstIndex(where: { $0.id == currentID }) else {
            return nil
        }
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
        let eligible = focusableRegions(in: scene, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry)
        guard let cur = eligible.first(where: { $0.id == currentID }),
              let fg = cur.focusGroupID, !fg.isEmpty else {
            return nil
        }
        let members = eligible.filter { $0.focusGroupID == fg }
        guard members.count > 1 else { return nil }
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
        let needle = prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        let eligible = focusableRegions(in: scene, minZOrder: minZOrder, requireVisibleGeometry: requireVisibleGeometry)
        let members = eligible.filter { $0.focusGroupID == focusGroupID }
        guard !members.isEmpty else { return nil }
        let startIdx: Int
        if let afterID, let idx = members.firstIndex(where: { $0.id == afterID }) {
            startIdx = (idx + 1) % members.count
        } else {
            startIdx = 0
        }
        for offset in 0..<members.count {
            let candidate = members[(startIdx + offset) % members.count]
            if candidate.label.lowercased().hasPrefix(needle) {
                return candidate
            }
        }
        return nil
    }
}
