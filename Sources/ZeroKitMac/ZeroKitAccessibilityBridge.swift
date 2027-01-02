#if os(macOS)
import AppKit
import Foundation
import ZeroKitCore

/// VoiceOver Custom Rotor categories supported by `ZeroKitAccessibilityBridge` (`NSAccessibilityCustomRotor`).
public enum ZeroKitAXRotorKind: Hashable, Sendable {
    case headings
    case links
    case textFields
    case landmarks
    case custom(String)

    public var systemType: NSAccessibilityCustomRotor.RotorType? {
        switch self {
        case .headings: return .heading
        case .links: return .link
        case .textFields: return .textField
        case .landmarks: return .landmark
        case .custom: return nil
        }
    }

    public var customLabel: String {
        switch self {
        case .headings: return "Headings"
        case .links: return "Links"
        case .textFields: return "Text Fields"
        case .landmarks: return "Landmarks"
        case .custom(let title): return title
        }
    }
}

/// Weak delegate bridging `NSAccessibilityCustomRotor` queries to live `ZeroKitAccessibilityBridge` elements.
@MainActor
private final class ZeroKitAXRotorSearchDelegate: NSObject, @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    weak var bridge: ZeroKitAccessibilityBridge?
    let kind: ZeroKitAXRotorKind

    init(bridge: ZeroKitAccessibilityBridge, kind: ZeroKitAXRotorKind) {
        self.bridge = bridge
        self.kind = kind
        super.init()
    }

    func rotor(
        _ rotor: NSAccessibilityCustomRotor,
        resultFor searchParameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        bridge?.searchRotor(kind: kind, parameters: searchParameters)
    }
}

/// Strictly lazy on-demand hierarchical semantic `NSAccessibility` projector for `ZeroKitCanvasView`:
/// - Zero `NSAccessibilityElement` allocations and zero notifications on 120Hz render frames when AX is inactive.
/// - Epoch + handle validation: evicted/detached elements and elements behind open modals cannot invoke actions.
/// - Supports both `scene.axContainers` landmarks (`ZeroKitAXContainerElement`) and `HitRegion.groupID` nesting.
/// - Post-render `syncNotifications(for:)` diffing layout, focus, value, and text selection changes on non-ignored targets.
/// - Full VoiceOver text protocol for both `ZeroKitCore.TextEditorState` and `ZeroKitTextInputDelegate`.
/// - Full VoiceOver increment/decrement for both `.slider` controls and `.carousel` sections.
@MainActor
public final class ZeroKitAccessibilityBridge {
    public weak var hostView: ZeroKitCanvasView?
    private var elementCache: [String: ZeroKitAXElement] = [:]
    private var containersByID: [String: ZeroKitAXContainerElement] = [:]
    private var orderedContainerElements: [ZeroKitAXContainerElement] = []
    private var orderedElements: [ZeroKitAXElement] = []
    private var topLevelElements: [NSAccessibilityElement] = []
    private var allLeafElements: [ZeroKitAXElement] = []
    private var cachedRotors: [NSAccessibilityCustomRotor] = []
    private var cachedRotorDelegates: [ZeroKitAXRotorSearchDelegate] = []
    private var cachedRotorKinds: [ZeroKitAXRotorKind] = []
    private var cachedRotorEpoch: UInt64 = 0
    private(set) var controllerEpoch: UInt64 = 1
    private var lastBuiltGeneration: UInt64 = 0
    private var lastBuiltEpoch: UInt64 = 0
    private var lastBuiltModalMinZ: Int? = nil
    public private(set) var axBuildCount: Int = 0
    public private(set) var hasBeenQueried: Bool = false

    // Diffing state for post-render AX notifications
    private var lastLayoutSignature: Int?
    private var lastFocusedElementID: String?
    private var lastObservedValues: [String: String] = [:]
    private var lastObservedTextSelection: (id: String, range: NSRange)?

    /// Optional test hook capturing every posted AX notification + target.
    public var onNotificationPosted: ((NSAccessibility.Notification, Any) -> Void)?
    /// Optional test hook capturing VoiceOver live announcements.
    public var onAnnouncementPosted: ((String, NSAccessibilityPriorityLevel) -> Void)?

    public init(hostView: ZeroKitCanvasView) {
        self.hostView = hostView
    }

    /// True when VoiceOver is running or a test notification hook is attached.
    public var isAXNotificationActive: Bool {
        NSWorkspace.shared.isVoiceOverEnabled || onNotificationPosted != nil
    }

    public func screenRect(forViewRectPt rectPt: CGRect) -> NSRect {
        guard let host = hostView, let win = host.window else { return .zero }
        guard !rectPt.isNull, !rectPt.isEmpty else { return .zero }
        let inWin = host.convert(rectPt, to: nil)
        return win.convertToScreen(inWin)
    }

    /// Explicitly invalidates all cached AX elements and containers (e.g. on controller swap or teardown).
    public func invalidateAll() {
        controllerEpoch &+= 1
        for el in elementCache.values { el.invalidate() }
        for container in containersByID.values { container.invalidate() }
        elementCache.removeAll(keepingCapacity: true)
        containersByID.removeAll(keepingCapacity: true)
        orderedContainerElements.removeAll(keepingCapacity: true)
        orderedElements.removeAll(keepingCapacity: true)
        topLevelElements.removeAll(keepingCapacity: true)
        allLeafElements.removeAll(keepingCapacity: true)
        cachedRotors.removeAll(keepingCapacity: false)
        cachedRotorDelegates.removeAll(keepingCapacity: false)
        cachedRotorKinds.removeAll(keepingCapacity: false)
        cachedRotorEpoch = 0
        lastBuiltGeneration = 0
        lastBuiltEpoch = 0
        lastBuiltModalMinZ = nil
        lastLayoutSignature = nil
        lastFocusedElementID = nil
        lastObservedValues.removeAll(keepingCapacity: true)
        lastObservedTextSelection = nil
        if isAXNotificationActive {
            postLayoutChanged()
        }
    }

    public func children() -> [Any] {
        hasBeenQueried = true
        rebuildIfNeeded()
        return orderedContainerElements.isEmpty ? orderedElements : topLevelElements
    }

    /// Lazily constructs `NSAccessibilityCustomRotor` entries for VoiceOver navigation (Headings, Links, Text Fields, or custom app rotors).
    public func customRotors() -> [NSAccessibilityCustomRotor] {
        hasBeenQueried = true
        let kinds = hostView?.controller?.accessibilityCustomRotors ?? [.headings, .links, .textFields]
        if cachedRotorEpoch == controllerEpoch && cachedRotorKinds == kinds && !cachedRotors.isEmpty {
            return cachedRotors
        }
        var rotors: [NSAccessibilityCustomRotor] = []
        var delegates: [ZeroKitAXRotorSearchDelegate] = []
        rotors.reserveCapacity(kinds.count)
        delegates.reserveCapacity(kinds.count)
        for kind in kinds {
            let del = ZeroKitAXRotorSearchDelegate(bridge: self, kind: kind)
            let rotor: NSAccessibilityCustomRotor
            if let sysType = kind.systemType {
                rotor = NSAccessibilityCustomRotor(rotorType: sysType, itemSearchDelegate: del)
            } else {
                rotor = NSAccessibilityCustomRotor(label: kind.customLabel, itemSearchDelegate: del)
            }
            delegates.append(del)
            rotors.append(rotor)
        }
        cachedRotorDelegates = delegates
        cachedRotors = rotors
        cachedRotorKinds = kinds
        cachedRotorEpoch = controllerEpoch
        return rotors
    }

    /// Executes a VoiceOver custom rotor search against the freshest live modal-gated accessibility tree.
    public func searchRotor(
        kind: ZeroKitAXRotorKind,
        parameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        hasBeenQueried = true
        rebuildIfNeeded()

        let candidates: [ZeroKitAXElement]
        if let explicitIDs = hostView?.controller?.accessibilityRotorTargetIDs(for: kind) {
            candidates = explicitIDs.compactMap { id -> ZeroKitAXElement? in
                guard let el = elementCache[id], el.isValid else { return nil }
                return el
            }
        } else {
            candidates = allLeafElements.filter { el in
                guard el.isValid, let r = el.region, r.isEnabled else { return false }
                switch kind {
                case .headings: return r.role == .heading
                case .links: return r.role == .link
                case .textFields: return r.role == .textField || r.role == .searchField || r.role == .textArea
                case .landmarks: return r.role == .group || r.role == .list || r.role == .scrollArea
                case .custom: return false
                }
            }
        }

        let filter = parameters.filterString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [ZeroKitAXElement]
        if filter.isEmpty {
            filtered = candidates
        } else {
            filtered = candidates.filter { el in
                guard let r = el.region else { return false }
                return r.label.lowercased().contains(filter) || (r.value ?? "").lowercased().contains(filter)
            }
        }
        guard !filtered.isEmpty else { return nil }

        let currentObj = parameters.currentItem?.targetElement as AnyObject?
        let currentIndex = currentObj.flatMap { cur in
            filtered.firstIndex(where: { ($0 as AnyObject) === cur })
        }

        let chosenIndex: Int
        switch parameters.searchDirection {
        case .next:
            if let cur = currentIndex {
                guard cur + 1 < filtered.count else { return nil }
                chosenIndex = cur + 1
            } else {
                chosenIndex = 0
            }
        case .previous:
            if let cur = currentIndex {
                guard cur > 0 else { return nil }
                chosenIndex = cur - 1
            } else {
                chosenIndex = filtered.count - 1
            }
        @unknown default:
            chosenIndex = 0
        }

        let target = filtered[chosenIndex]
        if let host = hostView, let rid = target.region?.id {
            _ = host.controller?.scrollRegionToVisible(regionID: rid, viewportPt: host.bounds.size)
        }
        guard validateElement(target, requireEnabled: true) != nil else { return nil }
        return NSAccessibilityCustomRotor.ItemResult(targetElement: target)
    }

    /// Returns the freshest `HitRegion` for `id` after ensuring the AX tree matches the current `sceneGeneration`.
    public func currentRegion(for id: String) -> HitRegion? {
        rebuildIfNeeded()
        return elementCache[id]?.region
    }

    public func hitTest(_ screenPoint: NSPoint) -> Any? {
        hasBeenQueried = true
        guard let host = hostView, !host.isHiddenOrHasHiddenAncestor, let win = host.window else { return nil }
        let winPt = win.convertPoint(fromScreen: screenPoint)
        let localPt = host.convert(winPt, from: nil)
        guard host.bounds.contains(localPt) else { return nil }

        // Respect floating sidebar passthrough safe-area clearance when active
        let isRTL = host.userInterfaceLayoutDirection == .rightToLeft
        let leadingSafe = host.effectiveLeadingSafeAreaPt
        if leadingSafe > 1 {
            if isRTL {
                if localPt.x > host.bounds.width - leadingSafe { return nil }
            } else {
                if localPt.x < leadingSafe { return nil }
            }
        }

        rebuildIfNeeded()

        // 1. Highest zOrder interactive leaf element (matches pointer hit-testing + 2D rotation 1:1)
        var bestInteractive: ZeroKitAXElement?
        for el in allLeafElements where el.isValid {
            guard let r = el.region, r.containsScreenPoint(localPt) else { continue }
            if let clip = r.clipRectPt, !clip.contains(localPt) { continue }
            let isActionable = r.isInteractive || r.role == .button || r.role == .card || r.role == .toggleChip || r.role == .toggle || r.role == .slider
            guard isActionable else { continue }
            if let cur = bestInteractive, let curR = cur.region {
                if r.zOrder >= curR.zOrder { bestInteractive = el }
            } else {
                bestInteractive = el
            }
        }
        if let bestInteractive { return bestInteractive }

        // 2. Non-interactive leaf element (headings, static text, disabled indicators)
        for el in allLeafElements.reversed() where el.isValid {
            guard let r = el.region, r.containsScreenPoint(localPt) else { continue }
            if let clip = r.clipRectPt, !clip.contains(localPt) { continue }
            return el
        }

        // 3. Deterministic reverse-order semantic container
        for container in orderedContainerElements.reversed() where container.isValid && container.visibleRectPt.contains(localPt) {
            return container
        }

        return nil
    }

    public func focusedElement() -> Any? {
        hasBeenQueried = true
        guard hostView?.isKeyboardFocusable != false else { return nil }
        rebuildIfNeeded()
        if let fid = hostView?.focusedElementID ?? hostView?.controller?.activeTextInputContext?.id,
           let el = elementCache[fid], el.isValid {
            return el
        }
        return nil
    }

    public func notifyFocusChanged() {
        guard hasBeenQueried || isAXNotificationActive, let host = hostView else { return }
        rebuildIfNeeded()
        let target: Any = focusedElement() ?? nonIgnoredNotificationTarget() ?? host
        post(.focusedUIElementChanged, target: target)
    }

    public func postFocusChanged(for id: String?) {
        guard isAXNotificationActive else { return }
        lastFocusedElementID = id
        if let id {
            rebuildIfNeeded()
            if let el = elementCache[id], el.isValid {
                post(.focusedUIElementChanged, target: el)
                return
            }
        }
        if let target = nonIgnoredNotificationTarget() {
            post(.focusedUIElementChanged, target: target)
        }
    }

    public func notifyValueChanged(regionID: String) {
        guard hasBeenQueried || isAXNotificationActive else { return }
        rebuildIfNeeded()
        if let el = elementCache[regionID], el.isValid {
            post(.valueChanged, target: el)
        }
    }

    public func postValueChanged(for id: String) {
        notifyValueChanged(regionID: id)
    }

    public func notifySelectedTextChanged(regionID: String) {
        guard hasBeenQueried || isAXNotificationActive else { return }
        rebuildIfNeeded()
        if let el = elementCache[regionID], el.isValid {
            post(.selectedTextChanged, target: el)
        }
    }

    public func notifyLayoutChanged() {
        guard hasBeenQueried || isAXNotificationActive, let host = hostView else { return }
        post(.layoutChanged, target: nonIgnoredNotificationTarget() ?? host)
    }

    public func postLayoutChanged() {
        guard isAXNotificationActive else { return }
        if let target = nonIgnoredNotificationTarget() {
            post(.layoutChanged, target: target)
        }
    }

    /// Posts a VoiceOver announcement on `NSApp`.
    public func postAnnouncement(_ message: String, priority: NSAccessibilityPriorityLevel = .medium) {
        guard isAXNotificationActive, !message.isEmpty else { return }
        let userInfo: [NSAccessibility.NotificationUserInfoKey: Any] = [
            .announcement: message,
            .priority: priority.rawValue
        ]
        if let hook = onNotificationPosted {
            hook(.announcementRequested, NSApp as Any)
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: userInfo)
    }

    /// Diffs structural layout, focus, stateful control values, and text selection after `lastScene` updates.
    /// Zero allocations and zero notifications when VoiceOver is inactive.
    public func syncNotifications(for scene: RenderScene) {
        guard isAXNotificationActive, let host = hostView else { return }

        var hasher = Hasher()
        hasher.combine(controllerEpoch)
        hasher.combine(host.activeModalMinZOrder)
        hasher.combine(scene.axContainers.count)
        for c in scene.axContainers { hasher.combine(c.id) }
        let sig = hasher.finalize()

        let layoutChanged = (lastLayoutSignature != nil && lastLayoutSignature != sig)
        let currentFocus = host.isKeyboardFocusable ? host.focusedElementID : nil
        let focusChanged = (currentFocus != lastFocusedElementID)

        var nextValues: [String: String] = [:]
        var changedValueIDs: [String] = []
        for r in scene.hitRegions {
            switch r.role {
            case .toggle, .toggleChip, .slider, .pageDot, .radioButton, .tab, .carousel, .disclosure, .textField, .textArea, .searchField:
                let valKey = "\(r.isSelected ? "1" : "0")|\(r.value ?? "")"
                nextValues[r.id] = valKey
                if let prev = lastObservedValues[r.id], prev != valKey {
                    changedValueIDs.append(r.id)
                }
            default:
                break
            }
        }
        let valuesChanged = !changedValueIDs.isEmpty

        let currentSelection: (id: String, range: NSRange)? = {
            if let ctx = host.controller?.activeTextInputContext,
               let ed = host.controller?.readActiveTextEditor() {
                return (ctx.id, NSRange(location: ed.selectionUTF16.lowerBound, length: ed.selectionUTF16.count))
            }
            if let textInput = host.controller?.textInputDelegate,
               let tid = textInput.activeTextRegionID {
                let resolvedID = scene.hitRegions.first(where: { $0.id == tid || $0.actionID == tid })?.id ?? tid
                return (resolvedID, textInput.selectedRange())
            }
            return nil
        }()
        let selectionChanged: Bool = {
            guard let cur = currentSelection else { return false }
            guard let prev = lastObservedTextSelection else { return true }
            return prev.id != cur.id || !NSEqualRanges(prev.range, cur.range)
        }()
        if currentSelection == nil {
            lastObservedTextSelection = nil
        }

        guard layoutChanged || focusChanged || valuesChanged || selectionChanged || lastLayoutSignature == nil else { return }

        lastLayoutSignature = sig
        lastObservedValues = nextValues
        lastObservedTextSelection = currentSelection
        rebuildIfNeeded()

        if layoutChanged {
            postLayoutChanged()
        }
        if focusChanged {
            lastFocusedElementID = currentFocus
            if let id = currentFocus, let el = elementCache[id], el.isValid {
                post(.focusedUIElementChanged, target: el)
            }
        }
        for id in changedValueIDs {
            if let el = elementCache[id], el.isValid {
                post(.valueChanged, target: el)
            }
        }
        if selectionChanged, let cur = currentSelection, let el = elementCache[cur.id], el.isValid {
            post(.selectedTextChanged, target: el)
        }
    }

    private func nonIgnoredNotificationTarget() -> Any? {
        if let window = hostView?.window { return window }
        return orderedContainerElements.first ?? orderedElements.first
    }

    private func post(_ notification: NSAccessibility.Notification, target: Any) {
        onNotificationPosted?(notification, target)
        NSAccessibility.post(element: target, notification: notification)
    }

    /// Posts a live VoiceOver announcement on macOS (e.g. "Row deleted", "Zoom 150%", "3 items selected").
    public func announce(_ message: String, priority: NSAccessibilityPriorityLevel = .medium) {
        guard !message.isEmpty else { return }
        onAnnouncementPosted?(message, priority)
        guard isAXNotificationActive || onAnnouncementPosted != nil else { return }
        let target: Any = hostView?.window ?? hostView ?? NSApp as Any
        let userInfo: [NSAccessibility.NotificationUserInfoKey: Any] = [
            .announcement: message,
            .priority: priority.rawValue
        ]
        NSAccessibility.post(element: target, notification: .announcementRequested, userInfo: userInfo)
    }

    func validateElement(_ element: ZeroKitAXElement, requireEnabled: Bool = false) -> HitRegion? {
        rebuildIfNeeded()
        guard element.isValid,
              element.epoch == controllerEpoch,
              let region = element.region,
              elementCache[element.regionID] === element else { return nil }
        if let minZ = hostView?.activeModalMinZOrder, region.zOrder < minZ { return nil }
        if let host = hostView,
           let zkw = host.window as? ZeroKitWindow,
           let blocker = zkw.blockingModalOrContextMenuCanvas(),
           blocker !== host {
            return nil
        }
        if requireEnabled && !region.isEnabled { return nil }
        return region
    }

    private func rebuildIfNeeded() {
        guard let host = hostView, let scene = host.lastScene else {
            for el in elementCache.values { el.invalidate() }
            for c in containersByID.values { c.invalidate() }
            elementCache.removeAll()
            containersByID.removeAll()
            orderedContainerElements.removeAll()
            orderedElements.removeAll()
            topLevelElements.removeAll()
            allLeafElements.removeAll()
            lastBuiltGeneration = 0
            lastBuiltEpoch = 0
            lastBuiltModalMinZ = nil
            return
        }

        let epoch = controllerEpoch
        let modalMinZ = host.activeModalMinZOrder
        if host.sceneGeneration > 0,
           lastBuiltGeneration == host.sceneGeneration,
           lastBuiltEpoch == epoch,
           lastBuiltModalMinZ == modalMinZ,
           (!topLevelElements.isEmpty || scene.hitRegions.isEmpty) {
            return
        }
        lastBuiltGeneration = host.sceneGeneration
        lastBuiltEpoch = epoch
        lastBuiltModalMinZ = modalMinZ
        axBuildCount += 1

        // 1. Build landmark containers from `scene.axContainers`
        var activeContainerIDs = Set<String>()
        var orderedContainers: [ZeroKitAXContainerElement] = []
        var childrenByLandmarkID: [String: [ZeroKitAXElement]] = [:]

        for desc in scene.axContainers {
            let visible: CGRect
            if let clip = desc.clipRectPt {
                guard !clip.isNull, !clip.isEmpty else { continue }
                visible = desc.rectPt.intersection(clip)
            } else {
                visible = desc.rectPt
            }
            guard !visible.isNull, visible.width >= 2, visible.height >= 2 else { continue }
            guard !activeContainerIDs.contains(desc.id) else { continue }
            activeContainerIDs.insert(desc.id)

            let container: ZeroKitAXContainerElement
            if let existing = containersByID[desc.id] {
                container = existing
            } else {
                container = ZeroKitAXContainerElement(id: desc.id, bridge: self)
                containersByID[desc.id] = container
            }
            container.update(from: desc, visibleRectPt: visible, epoch: epoch)
            orderedContainers.append(container)
            childrenByLandmarkID[desc.id] = []
        }

        // 2. Build leaf & region-container AX elements from `scene.hitRegions`
        var seenKeys = Set<String>()
        var seenRawIDs: [String: Int] = [:]
        var activePairs: [(uniqueID: String, region: HitRegion, visibleRect: CGRect)] = []
        activePairs.reserveCapacity(scene.hitRegions.count)

        for region in scene.hitRegions {
            if let modalMinZ, region.zOrder < modalMinZ { continue }
            let baseRect = region.screenBoundingRectPt
            let visibleRect: CGRect
            if let clip = region.clipRectPt {
                guard !clip.isNull, !clip.isEmpty else { continue }
                visibleRect = baseRect.intersection(clip)
            } else {
                visibleRect = baseRect
            }
            guard !visibleRect.isNull, visibleRect.width >= 2, visibleRect.height >= 2 else { continue }

            let dupCount = seenRawIDs[region.id, default: 0]
            seenRawIDs[region.id] = dupCount + 1
            let uniqueID = dupCount == 0 ? region.id : "\(region.id)#\(dupCount)"
            seenKeys.insert(uniqueID)
            activePairs.append((uniqueID, region, visibleRect))

            let el: ZeroKitAXElement
            if let cached = elementCache[uniqueID] {
                el = cached
            } else {
                el = ZeroKitAXElement(id: uniqueID, hostView: host, bridge: self)
                elementCache[uniqueID] = el
            }
            el.update(from: region, visibleRectPt: visibleRect, parent: host, epoch: epoch)
        }

        // 3. Assemble hierarchical parent <-> children links (supporting BOTH AXContainer landmarks AND HitRegion.groupID nesting)
        var nextLeaves: [ZeroKitAXElement] = []
        var ungroupedTopLevel: [ZeroKitAXElement] = []
        var childrenByRegionParent: [String: [ZeroKitAXElement]] = [:]
        nextLeaves.reserveCapacity(activePairs.count)

        for pair in activePairs {
            guard let el = elementCache[pair.uniqueID] else { continue }
            nextLeaves.append(el)
            if let gid = pair.region.groupID, gid != pair.uniqueID {
                if activeContainerIDs.contains(gid), let landmark = containersByID[gid] {
                    el.setAccessibilityParent(landmark)
                    el.parentContainer = landmark
                    childrenByLandmarkID[gid, default: []].append(el)
                } else if let parentEl = elementCache[gid] {
                    el.setAccessibilityParent(parentEl)
                    el.parentContainer = nil
                    childrenByRegionParent[gid, default: []].append(el)
                } else {
                    el.setAccessibilityParent(host)
                    el.parentContainer = nil
                    ungroupedTopLevel.append(el)
                }
            } else {
                el.setAccessibilityParent(host)
                el.parentContainer = nil
                ungroupedTopLevel.append(el)
            }
        }

        for pair in activePairs {
            guard let el = elementCache[pair.uniqueID] else { continue }
            if let kids = childrenByRegionParent[pair.uniqueID], !kids.isEmpty {
                el.setAccessibilityChildren(kids)
            } else {
                el.setAccessibilityChildren(nil)
            }
        }

        // 4. Invalidate & prune evicted elements
        for (id, oldEl) in elementCache where !seenKeys.contains(id) {
            oldEl.invalidate()
        }
        elementCache = elementCache.filter { seenKeys.contains($0.key) }

        // 5. Populate non-empty landmark containers and prune empty ones
        var nextTopLevel: [NSAccessibilityElement] = []
        var keptContainers: [ZeroKitAXContainerElement] = []
        var keptContainerIDs = Set<String>()
        nextTopLevel.reserveCapacity(orderedContainers.count + ungroupedTopLevel.count)
        for container in orderedContainers {
            let kids = childrenByLandmarkID[container.id] ?? []
            if !kids.isEmpty {
                container.setChildren(kids)
                nextTopLevel.append(container)
                keptContainers.append(container)
                keptContainerIDs.insert(container.id)
            }
        }
        for (cid, container) in containersByID where !keptContainerIDs.contains(cid) {
            container.invalidate()
            containersByID.removeValue(forKey: cid)
        }
        nextTopLevel.append(contentsOf: ungroupedTopLevel)

        orderedContainerElements = keptContainers
        orderedElements = ungroupedTopLevel
        allLeafElements = nextLeaves
        topLevelElements = nextTopLevel
    }
}

// MARK: - Semantic Container Accessibility Element (`AXGroup` / `AXList` / `AXScrollArea` / `AXToolbar` / `AXMenu`)

@MainActor
public final class ZeroKitAXContainerElement: NSAccessibilityElement {
    public let id: String
    private weak var bridge: ZeroKitAccessibilityBridge?
    public private(set) var descriptor: AXContainer?
    public private(set) var visibleRectPt: CGRect = .zero
    fileprivate var epoch: UInt64 = 0
    public private(set) var isValid: Bool = true
    private var childElements: [ZeroKitAXElement] = []

    public init(id: String, bridge: ZeroKitAccessibilityBridge) {
        self.id = id
        self.bridge = bridge
        super.init()
    }

    func update(from descriptor: AXContainer, visibleRectPt: CGRect, epoch: UInt64) {
        self.descriptor = descriptor
        self.visibleRectPt = visibleRectPt
        self.epoch = epoch
        self.isValid = true
    }

    func setChildren(_ children: [ZeroKitAXElement]) {
        self.childElements = children
    }

    public func invalidate() {
        isValid = false
        descriptor = nil
        childElements.removeAll()
    }

    public override func isAccessibilityElement() -> Bool { isValid }

    public override func accessibilityParent() -> Any? {
        isValid ? bridge?.hostView : nil
    }

    public override func accessibilityChildren() -> [Any]? {
        isValid ? childElements : []
    }

    public override func accessibilityFrame() -> NSRect {
        guard isValid else { return .zero }
        return bridge?.screenRect(forViewRectPt: visibleRectPt) ?? .zero
    }

    public override func accessibilityIdentifier() -> String { id }

    public override func accessibilityLabel() -> String? {
        isValid ? descriptor?.label : nil
    }

    public override func accessibilityRole() -> NSAccessibility.Role? {
        guard isValid, let role = descriptor?.role else { return .group }
        switch role {
        case .group: return .group
        case .list: return .list
        case .scrollArea: return .scrollArea
        case .toolbar: return .toolbar
        case .menu: return .menu
        }
    }
}

// MARK: - Individual Semantic Accessibility Element

/// Semantic macOS `NSAccessibilityElement` projected directly from a `ZeroKitCore.HitRegion`,
/// supporting both `TextEditorState` and `ZeroKitTextInputDelegate`, VoiceOver Rotor custom actions,
/// carousel & slider increment/decrement, context-menu presentation, and live modal-trap validation.
@MainActor
public final class ZeroKitAXElement: NSAccessibilityElement {
    public let regionID: String
    public var id: String { regionID }
    private weak var hostView: ZeroKitCanvasView?
    private weak var bridge: ZeroKitAccessibilityBridge?
    fileprivate weak var parentContainer: ZeroKitAXContainerElement?
    fileprivate var region: HitRegion?
    public private(set) var visibleRectPt: CGRect = .zero
    fileprivate var epoch: UInt64 = 0
    public private(set) var isValid: Bool = true

    public init(id: String, hostView: ZeroKitCanvasView, bridge: ZeroKitAccessibilityBridge? = nil) {
        self.regionID = id
        self.hostView = hostView
        self.bridge = bridge ?? hostView.axBridge
        super.init()
    }

    public func invalidate() {
        isValid = false
        region = nil
        parentContainer = nil
    }

    public func update(from region: HitRegion, visibleRectPt: CGRect? = nil, parent: Any? = nil, epoch: UInt64 = 0) {
        self.isValid = true
        self.region = region
        self.visibleRectPt = visibleRectPt ?? region.screenBoundingRectPt
        self.epoch = epoch
        setAccessibilityParent(parent ?? hostView)
        setAccessibilityIdentifier(regionID)
        setAccessibilityLabel(region.label)
        setAccessibilityEnabled(region.isEnabled)
        setAccessibilityRole(Self.mapRole(region.role))
        if region.isSecure {
            setAccessibilitySubrole(.secureTextField)
        } else {
            switch region.role {
            case .toggle, .toggleChip:
                setAccessibilitySubrole(.switch)
            case .searchField:
                setAccessibilitySubrole(.searchField)
            case .pageDot, .tab:
                setAccessibilitySubrole(NSAccessibility.Subrole(rawValue: "AXTabButton"))
            default:
                setAccessibilitySubrole(nil)
            }
        }
        if let val = region.value {
            let safeVal = region.isSecure ? (val.isEmpty ? "" : String(repeating: "•", count: val.count)) : val
            super.setAccessibilityValue(safeVal)
        } else if region.role == .staticText || region.role == .heading {
            super.setAccessibilityValue(region.label)
        } else if region.role == .toggle || region.role == .toggleChip || region.role == .pageDot || region.role == .radioButton || region.role == .tab || region.role == .disclosure {
            super.setAccessibilityValue(NSNumber(value: region.isSelected ? 1 : 0))
        } else {
            super.setAccessibilityValue(nil)
        }
        if region.role == .heading {
            setAccessibilityTitle(region.label)
        } else if region.role == .staticText {
            setAccessibilityTitle(nil)
        } else {
            setAccessibilityTitle(region.label)
        }
    }

    public override func isAccessibilityElement() -> Bool { isValid }

    public override func accessibilityRoleDescription() -> String? {
        guard isValid, let r = region else { return nil }
        if let custom = r.roleDescription { return custom }
        if r.role == .heading { return "heading" }
        return nil
    }

    public override func accessibilityHelp() -> String? {
        isValid ? region?.help : nil
    }

    public override func isAccessibilitySelected() -> Bool {
        isValid ? (region?.isSelected ?? false) : false
    }

    public override func isAccessibilityDisclosed() -> Bool {
        guard isValid, let r = region else { return false }
        if let exp = r.isExpanded { return exp }
        return r.role == .disclosure ? r.isSelected : false
    }

    public override func accessibilityMinValue() -> Any? {
        guard isValid, let nr = region?.numericRange else { return nil }
        return NSNumber(value: nr.lowerBound)
    }

    public override func accessibilityMaxValue() -> Any? {
        guard isValid, let nr = region?.numericRange else { return nil }
        return NSNumber(value: nr.upperBound)
    }

    public override func accessibilityFrame() -> NSRect {
        guard isValid, let host = hostView, let win = host.window,
              let r = host.axBridge.currentRegion(for: regionID) ?? region else { return .zero }
        let baseRect = r.screenBoundingRectPt
        let clipped = r.clipRectPt.map { baseRect.intersection($0) } ?? baseRect
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return .zero }
        let inWin = host.convert(clipped, to: nil)
        return win.convertToScreen(inWin)
    }

    public override func isAccessibilityFocused() -> Bool {
        guard isValid, let host = hostView, host.isKeyboardFocusable else { return false }
        if host.focusedElementID == regionID { return true }
        return region?.isFocused ?? false
    }

    public override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        guard isValid, let r = region else { return false }
        switch selector {
        case #selector(accessibilityPerformPress):
            if r.actionID.hasPrefix(ZeroKitWindowStoplights.actionPrefix) {
                guard let host = hostView,
                      !host.isHiddenOrHasHiddenAncestor,
                      let zkw = host.window as? ZeroKitWindow,
                      zkw.hasCustomWindowChrome,
                      zkw.showsCustomStoplights,
                      !zkw.hasBlockingModalOrContextMenu() else { return false }
                let clipped = r.clipRectPt.map { r.screenBoundingRectPt.intersection($0) } ?? r.screenBoundingRectPt
                return r.isEnabled && r.rawBodyScale > 0.001 && !clipped.isNull && clipped.width > 0 && clipped.height > 0
            }
            return r.isInteractive && r.isEnabled
        case #selector(accessibilityPerformShowMenu):
            return r.supportsContextMenu && r.isEnabled
        case #selector(accessibilityPerformIncrement), #selector(accessibilityPerformDecrement):
            return (r.carouselSectionID != nil || r.role == .slider) && r.isEnabled
        case #selector(isAccessibilityDisclosed):
            return r.role == .disclosure || r.isExpanded != nil
        case #selector(accessibilityMinValue), #selector(accessibilityMaxValue):
            return r.numericRange != nil
        case #selector(accessibilityValue):
            switch r.role {
            case .heading, .staticText, .toggle, .toggleChip, .slider, .pageDot, .radioButton, .tab, .disclosure, .carousel, .textField, .textArea, .searchField, .progressIndicator:
                return true
            default:
                return r.value != nil
            }
        case #selector(setAccessibilityValue(_:)),
             #selector(accessibilityNumberOfCharacters),
             #selector(accessibilitySelectedText),
             #selector(setAccessibilitySelectedText(_:)),
             #selector(accessibilitySelectedTextRange),
             #selector(setAccessibilitySelectedTextRange(_:)),
             #selector(accessibilityVisibleCharacterRange),
             #selector(accessibilityString(for:)),
             #selector(accessibilityLine(for:)),
             #selector(accessibilityRange(forLine:)),
             #selector(accessibilityFrame(for:)),
             #selector(accessibilityPerformConfirm):
            return r.role == .textField || r.role == .textArea || r.role == .searchField
        default:
            return super.isAccessibilitySelectorAllowed(selector)
        }
    }

    public override func setAccessibilityFocused(_ focused: Bool) {
        guard isValid, let host = hostView else { return }
        if focused {
            guard host.isKeyboardFocusable else { return }
            guard bridge?.validateElement(self, requireEnabled: true) != nil else { return }
            host.window?.makeFirstResponder(host)
            host.setKeyboardFocus(to: regionID)
            _ = host.scrollElementToVisible(id: regionID)
        } else if host.focusedElementID == regionID {
            host.setKeyboardFocus(to: nil)
        }
    }

    public override func accessibilityPerformPress() -> Bool {
        guard let host = hostView,
              let r = bridge?.validateElement(self, requireEnabled: true),
              r.isEnabled else { return false }
        if r.actionID.hasPrefix(ZeroKitWindowStoplights.actionPrefix) {
            guard !host.isHiddenOrHasHiddenAncestor,
                  host.controller?.modalMinZOrder == nil,
                  host.controller?.isModalOverlayOpen != true,
                  !host.hasActiveContextMenuBlocking,
                  let zkw = host.window as? ZeroKitWindow,
                  zkw.hasCustomWindowChrome,
                  zkw.showsCustomStoplights,
                  !zkw.hasBlockingModalOrContextMenu() else { return false }
            let winPt = host.convert(r.screenCenterPt, to: nil)
            guard zkw.canActivateRenderedStoplight(actionID: r.actionID, in: host, atWindowPoint: winPt) else {
                return false
            }
            return ZeroKitWindowStoplights.handleAction(r.actionID, window: zkw)
        }
        guard r.isInteractive else { return false }
        host.performAccessibilityPress(regionID: r.id, actionID: r.actionID, centerPt: r.screenCenterPt)
        return true
    }

    public override func accessibilityPerformShowMenu() -> Bool {
        guard let host = hostView,
              let r = bridge?.validateElement(self, requireEnabled: true),
              r.supportsContextMenu else { return false }
        return host.presentContextMenu(forActionID: r.actionID, atViewPoint: r.screenCenterPt)
    }

    public override func accessibilityPerformIncrement() -> Bool {
        guard let host = hostView,
              let r = bridge?.validateElement(self, requireEnabled: true) else { return false }
        if let carouselID = r.carouselSectionID {
            host.performCarouselStep(sectionID: carouselID, delta: 1)
            return true
        }
        if r.role == .slider {
            host.performSliderStep(actionID: r.actionID, delta: 1)
            return true
        }
        return false
    }

    public override func accessibilityPerformDecrement() -> Bool {
        guard let host = hostView,
              let r = bridge?.validateElement(self, requireEnabled: true) else { return false }
        if let carouselID = r.carouselSectionID {
            host.performCarouselStep(sectionID: carouselID, delta: -1)
            return true
        }
        if r.role == .slider {
            host.performSliderStep(actionID: r.actionID, delta: -1)
            return true
        }
        return false
    }

    @objc public func accessibilityPerformScrollToVisible() -> Bool {
        guard let host = hostView,
              let r = bridge?.validateElement(self, requireEnabled: false) else { return false }
        return host.scrollElementToVisible(id: r.id)
    }

    public override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let host = hostView,
              let r = bridge?.validateElement(self, requireEnabled: true) else { return nil }
        let actions = host.accessibilityCustomActions(for: r.actionID, supportsContextMenu: r.supportsContextMenu)
        return actions.isEmpty ? nil : actions
    }

    public override func accessibilityPerformConfirm() -> Bool {
        guard let host = hostView,
              bridge?.validateElement(self, requireEnabled: true) != nil else { return false }
        if host.controller?.activeTextInputContext?.id == regionID {
            host.controller?.handleTextInputSubmit()
            host.requestRender()
            return true
        }
        if let textInput = activateTextDelegateIfNeeded(), textInput.handleSubmit() {
            host.requestRender()
            return true
        }
        return accessibilityPerformPress()
    }

    public override func setAccessibilityValue(_ value: Any?) {
        guard isValid, let str = value as? String, let host = hostView,
              let r = bridge?.validateElement(self, requireEnabled: true) else { return }
        let safeStored = r.isSecure ? (str.isEmpty ? "" : String(repeating: "•", count: str.count)) : str
        super.setAccessibilityValue(safeStored)
        if host.controller?.activeTextInputContext?.id == regionID {
            host.controller?.mutateActiveTextEditor { editor in
                editor.setText(str)
            }
            host.requestRender()
            return
        }
        if let textInput = activateTextDelegateIfNeeded() {
            textInput.replaceAllText(str)
            host.requestRender()
        }
    }

    public override func setAccessibilitySelectedText(_ selectedText: String?) {
        guard isValid, let str = selectedText, let host = hostView,
              bridge?.validateElement(self, requireEnabled: true) != nil else { return }
        if host.controller?.activeTextInputContext?.id == regionID {
            host.controller?.mutateActiveTextEditor { editor in
                editor.insertText(str)
            }
            host.requestRender()
            return
        }
        if let textInput = activateTextDelegateIfNeeded() {
            textInput.insertText(str, replacementRange: NSRange(location: NSNotFound, length: 0))
            host.requestRender()
        }
    }

    // MARK: - Native macOS Accessibility Text Protocol (VoiceOver / Screen Readers)

    private func textContext() -> (state: TextEditorState, ctx: ActiveTextInputContext, atlas: GlyphAtlas)? {
        guard let host = hostView,
              let r = region,
              r.role == .textField || r.role == .textArea || r.role == .searchField,
              let pair = host.controller?.textEditorContext(forRegionID: regionID) else {
            return nil
        }
        return (pair.state, pair.ctx, host.compositor.atlas)
    }

    private func activeTextDelegate() -> ZeroKitTextInputDelegate? {
        guard let r = bridge?.validateElement(self, requireEnabled: false),
              r.role == .textField || r.role == .textArea || r.role == .searchField,
              let textInput = hostView?.controller?.textInputDelegate,
              let activeID = textInput.activeTextRegionID,
              activeID == r.id || activeID == r.actionID else { return nil }
        return textInput
    }

    private func activateTextDelegateIfNeeded() -> ZeroKitTextInputDelegate? {
        if let existing = activeTextDelegate() { return existing }
        guard let host = hostView,
              host.isKeyboardFocusable,
              let r = bridge?.validateElement(self, requireEnabled: true),
              r.role == .textField || r.role == .textArea || r.role == .searchField else { return nil }
        host.window?.makeFirstResponder(host)
        host.setKeyboardFocus(to: regionID)
        host.performAccessibilityPress(regionID: r.id, actionID: r.actionID, centerPt: r.screenCenterPt)
        return activeTextDelegate()
    }

    public override func accessibilityNumberOfCharacters() -> Int {
        guard isValid else { return 0 }
        if let tc = textContext() { return tc.state.utf16Length }
        if let textInput = activeTextDelegate() { return (textInput.currentText as NSString).length }
        let text = region?.value ?? ((region?.role == .staticText || region?.role == .heading) ? region?.label : nil)
        return (text as NSString?)?.length ?? 0
    }

    public override func accessibilitySelectedText() -> String? {
        guard let liveRegion = bridge?.validateElement(self, requireEnabled: false) else { return nil }
        let isSec = liveRegion.isSecure
        if let tc = textContext() {
            let sel = tc.state.selectedText
            return isSec ? String(repeating: "•", count: sel.count) : sel
        }
        guard let textInput = activeTextDelegate() else { return nil }
        let ns = textInput.currentText as NSString
        let sel = textInput.selectedRange()
        guard sel.location != NSNotFound, sel.location >= 0, sel.length >= 0 else { return "" }
        let lo = min(sel.location, ns.length)
        let len = min(sel.length, ns.length - lo)
        if isSec {
            return String(repeating: "•", count: len)
        }
        return ns.substring(with: NSRange(location: lo, length: len))
    }

    public override func accessibilitySelectedTextRange() -> NSRange {
        if let tc = textContext() {
            return NSRange(location: tc.state.selectionUTF16.lowerBound, length: tc.state.selectionUTF16.count)
        }
        return activeTextDelegate()?.selectedRange() ?? NSRange(location: 0, length: 0)
    }

    public override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        guard let host = hostView, range.location != NSNotFound, range.location >= 0 else { return }
        if host.controller?.activeTextInputContext?.id == regionID {
            host.controller?.mutateActiveTextEditor { editor in
                let len = editor.utf16Length
                let lo = max(0, min(len, range.location))
                let add = max(0, min(len - lo, range.length))
                editor.setSelection(utf16Range: lo..<(lo + add), anchor: lo)
            }
            host.requestRender()
            return
        }
        if let textInput = activateTextDelegateIfNeeded() {
            textInput.setSelectedRange(range)
            host.requestRender()
        }
    }

    public override func accessibilityVisibleCharacterRange() -> NSRange {
        NSRange(location: 0, length: accessibilityNumberOfCharacters())
    }

    public override func accessibilityString(for range: NSRange) -> String? {
        guard range.location != NSNotFound, range.location >= 0,
              let liveRegion = bridge?.validateElement(self, requireEnabled: false) else { return nil }
        let isSec = liveRegion.isSecure
        if let tc = textContext() {
            let len = tc.state.utf16Length
            let lo = max(0, min(len, range.location))
            let add = max(0, min(len - lo, range.length))
            if isSec {
                return String(repeating: "•", count: add)
            }
            return tc.state.substring(inUTF16Range: lo..<(lo + add))
        }
        if let textInput = activeTextDelegate() {
            let ns = textInput.currentText as NSString
            let lo = max(0, min(ns.length, range.location))
            let add = max(0, min(ns.length - lo, range.length))
            if isSec {
                return String(repeating: "•", count: add)
            }
            return ns.substring(with: NSRange(location: lo, length: add))
        }
        let fallback = liveRegion.value ?? ((liveRegion.role == .staticText || liveRegion.role == .heading) ? liveRegion.label : nil)
        guard let val = fallback as NSString? else { return nil }
        let lo = max(0, min(val.length, range.location))
        let add = max(0, min(val.length - lo, range.length))
        if isSec {
            return String(repeating: "•", count: add)
        }
        return val.substring(with: NSRange(location: lo, length: add))
    }

    public override func accessibilityLine(for index: Int) -> Int {
        guard let tc = textContext() else { return 0 }
        return tc.ctx.layout.lineIndex(forUTF16: index)
    }

    public override func accessibilityRange(forLine line: Int) -> NSRange {
        if let tc = textContext() {
            guard line >= 0, line < tc.ctx.layout.lines.count else {
                return NSRange(location: NSNotFound, length: 0)
            }
            let r = tc.ctx.layout.lines[line].utf16Range
            return NSRange(location: r.lowerBound, length: r.count)
        }
        if let textInput = activeTextDelegate() {
            guard line == 0 else { return NSRange(location: NSNotFound, length: 0) }
            return NSRange(location: 0, length: (textInput.currentText as NSString).length)
        }
        return NSRange(location: NSNotFound, length: 0)
    }

    public override func accessibilityFrame(for range: NSRange) -> NSRect {
        guard let host = hostView, let win = host.window,
              range.location != NSNotFound, range.location >= 0 else {
            return accessibilityFrame()
        }
        if let tc = textContext() {
            let len = tc.state.utf16Length
            let lo = max(0, min(len, range.location))
            let span = max(1, max(0, range.length))
            let hi = lo + min(span, len - lo)
            let p0 = tc.ctx.layout.caretPoint(forUTF16: lo, atlas: tc.atlas)
            let p1 = tc.ctx.layout.caretPoint(forUTF16: hi, atlas: tc.atlas)
            let x = tc.ctx.rectPt.minX + 12 + CGFloat(min(p0.xPt, p1.xPt) - tc.state.scrollX)
            let y = tc.ctx.rectPt.minY + 10 + CGFloat(min(p0.yPt, p1.yPt) - tc.state.scrollY)
            let w = max(6.0, CGFloat(abs(p1.xPt - p0.xPt)))
            let h = max(CGFloat(tc.ctx.layout.lineHeightPt), CGFloat(abs(p1.yPt - p0.yPt)) + CGFloat(tc.ctx.layout.lineHeightPt))
            let inWin = host.convert(NSRect(x: x, y: y, width: w, height: h), to: nil)
            return win.convertToScreen(inWin)
        }
        if let textInput = activeTextDelegate() {
            let viewRect = textInput.firstRectInViewPt(forCharacterRange: range, actualRange: nil)
            if !viewRect.isEmpty {
                return win.convertToScreen(host.convert(viewRect, to: nil))
            }
        }
        return accessibilityFrame()
    }

    public nonisolated static func mapRole(_ role: AXRole) -> NSAccessibility.Role {
        NSAccessibility.Role(rawValue: role.axRoleName)
    }

    /// Exact exported AppKit `NSAccessibility.Role` string (`AXRadioButton`, `AXTextArea`, etc.).
    public nonisolated static func exportedRoleName(for role: AXRole) -> String {
        role.axRoleName
    }

    public override func accessibilityIdentifier() -> String {
        regionID
    }
}

extension ZeroKitAXElement: @preconcurrency NSAccessibilityElementProtocol {}
#endif
