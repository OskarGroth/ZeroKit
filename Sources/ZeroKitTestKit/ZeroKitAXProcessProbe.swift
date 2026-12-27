#if os(macOS)
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Snapshot of a live macOS Accessibility element read through the real `AXUIElement` IPC boundary.
public struct AXProcessElementSnapshot: Equatable, Sendable {
    public let role: String
    public let subrole: String?
    public let title: String?
    public let identifier: String?
    public let value: String?
    public let isEnabled: Bool?
    public let isFocused: Bool?
    public let frameScreen: CGRect?
    public let childCount: Int

    public init(
        role: String,
        subrole: String? = nil,
        title: String? = nil,
        identifier: String? = nil,
        value: String? = nil,
        isEnabled: Bool? = nil,
        isFocused: Bool? = nil,
        frameScreen: CGRect? = nil,
        childCount: Int = 0
    ) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.identifier = identifier
        self.value = value
        self.isEnabled = isEnabled
        self.isFocused = isFocused
        self.frameScreen = frameScreen
        self.childCount = childCount
    }
}

/// Result of a real-PID `AXUIElementCreateApplication(getpid())` IPC verification pass.
public struct AXProcessAuditResult: Sendable {
    public enum Status: String, Sendable {
        case passed
        case failed
        case skippedUntrusted
        case skippedUnavailable
    }

    public let status: Status
    public let isProcessTrusted: Bool
    public let inspectedElementCount: Int
    public let focusedElement: AXProcessElementSnapshot?
    public let elements: [AXProcessElementSnapshot]
    public let violations: [String]
    public let axErrorCode: Int32?

    public var passed: Bool { status == .passed }

    public init(
        status: Status,
        isProcessTrusted: Bool,
        inspectedElementCount: Int,
        focusedElement: AXProcessElementSnapshot?,
        elements: [AXProcessElementSnapshot],
        violations: [String],
        axErrorCode: Int32? = nil
    ) {
        self.status = status
        self.isProcessTrusted = isProcessTrusted
        self.inspectedElementCount = inspectedElementCount
        self.focusedElement = focusedElement
        self.elements = elements
        self.violations = violations
        self.axErrorCode = axErrorCode
    }
}

public typealias AXProcessProbe = ZeroKitAXProcessProbe

/// Opt-in live macOS `AXUIElementCreateApplication(getpid())` IPC verification helper.
///
/// While in-process `NSAccessibility` checks validate Swift bridge logic, this probe queries
/// the real macOS Accessibility server IPC layer for the current process to prove that
/// VoiceOver-visible roles, titles, identifiers, focus ownership, frames, and secure-field
/// redaction contracts hold end-to-end.
///
/// On headless CI environments without macOS Accessibility TCC trust, `auditCurrentProcess`
/// gracefully reports `.skippedUntrusted` unless `requireTrusted: true` is passed.
public enum ZeroKitAXProcessProbe {
    /// Returns `true` when the current process holds macOS Accessibility TCC trust.
    public static var isProcessTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Walks the current process's live `AXUIElement` tree up to `maxDepth` / `maxNodes`.
    public static func inspectCurrentProcess(
        maxDepth: Int = 8,
        maxNodes: Int = 256
    ) -> AXProcessAuditResult {
        auditCurrentProcess(
            requiredIdentifiers: [],
            requiredRoles: [],
            forbiddenValueSubstrings: [],
            requireTrusted: false,
            maxDepth: maxDepth,
            maxNodes: maxNodes
        )
    }

    /// Queries the real `AXUIElementCreateApplication(getpid())` IPC tree and asserts role,
    /// identifier, focus, and secure-redaction contracts.
    public static func auditCurrentProcess(
        requiredIdentifiers: [String] = [],
        requiredRoles: [String] = [],
        forbiddenValueSubstrings: [String] = [],
        expectedFocusedIdentifier: String? = nil,
        requireTrusted: Bool = false,
        maxDepth: Int = 8,
        maxNodes: Int = 256
    ) -> AXProcessAuditResult {
        let trusted = AXIsProcessTrusted()
        if !trusted {
            if requireTrusted {
                return AXProcessAuditResult(
                    status: .failed,
                    isProcessTrusted: false,
                    inspectedElementCount: 0,
                    focusedElement: nil,
                    elements: [],
                    violations: ["AXIsProcessTrusted() is false; grant Accessibility permission or set requireTrusted: false."]
                )
            }
            return AXProcessAuditResult(
                status: .skippedUntrusted,
                isProcessTrusted: false,
                inspectedElementCount: 0,
                focusedElement: nil,
                elements: [],
                violations: []
            )
        }

        // Same-process `AXUIElementCreateApplication(getpid())` sends a Mach IPC request back to
        // this process's main thread. If called synchronously from the main thread, pumping the
        // main RunLoop while running the AX client on a background queue avoids self-deadlock.
        if Thread.isMainThread {
            final class ResultBox: @unchecked Sendable {
                var result: AXProcessAuditResult?
            }
            let box = ResultBox()
            let doneLock = NSLock()
            var finished = false
            DispatchQueue.global(qos: .userInitiated).async {
                let res = performAuditOffMainThread(
                    requiredIdentifiers: requiredIdentifiers,
                    requiredRoles: requiredRoles,
                    forbiddenValueSubstrings: forbiddenValueSubstrings,
                    expectedFocusedIdentifier: expectedFocusedIdentifier,
                    maxDepth: maxDepth,
                    maxNodes: maxNodes
                )
                doneLock.lock()
                box.result = res
                finished = true
                doneLock.unlock()
            }
            let deadline = Date(timeIntervalSinceNow: 2.5)
            while Date() < deadline {
                doneLock.lock()
                let isDone = finished
                doneLock.unlock()
                if isDone { break }
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            }
            doneLock.lock()
            let finalRes = box.result
            doneLock.unlock()
            if let finalRes {
                return finalRes
            }
            return AXProcessAuditResult(
                status: .failed,
                isProcessTrusted: true,
                inspectedElementCount: 0,
                focusedElement: nil,
                elements: [],
                violations: ["Timed out waiting for same-process AXUIElement IPC response."]
            )
        }

        return performAuditOffMainThread(
            requiredIdentifiers: requiredIdentifiers,
            requiredRoles: requiredRoles,
            forbiddenValueSubstrings: forbiddenValueSubstrings,
            expectedFocusedIdentifier: expectedFocusedIdentifier,
            maxDepth: maxDepth,
            maxNodes: maxNodes
        )
    }

    private static func performAuditOffMainThread(
        requiredIdentifiers: [String],
        requiredRoles: [String],
        forbiddenValueSubstrings: [String],
        expectedFocusedIdentifier: String?,
        maxDepth: Int,
        maxNodes: Int
    ) -> AXProcessAuditResult {
        let appElement = AXUIElementCreateApplication(getpid())
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var roleProbe: CFTypeRef?
        let rootErr = AXUIElementCopyAttributeValue(appElement, kAXRoleAttribute as CFString, &roleProbe)
        if rootErr != .success {
            return AXProcessAuditResult(
                status: .skippedUnavailable,
                isProcessTrusted: true,
                inspectedElementCount: 0,
                focusedElement: nil,
                elements: [],
                violations: [],
                axErrorCode: rootErr.rawValue
            )
        }
        var collected: [AXProcessElementSnapshot] = []
        collected.reserveCapacity(min(maxNodes, 128))

        let focusedSnapshot: AXProcessElementSnapshot? = {
            if let focusedEl = copyElementAttribute(appElement, kAXFocusedUIElementAttribute as CFString) {
                return snapshot(of: focusedEl)
            }
            return nil
        }()

        // Traverse application windows (or direct children as fallback), plus the app element itself.
        var roots: [AXUIElement] = copyElementArrayAttribute(appElement, kAXWindowsAttribute as CFString)
        if roots.isEmpty {
            roots = copyElementArrayAttribute(appElement, kAXChildrenAttribute as CFString)
        }
        if roots.isEmpty {
            let appSnap = snapshot(of: appElement)
            if appSnap.role != "AXUnknown" {
                collected.append(appSnap)
            } else {
                return AXProcessAuditResult(
                    status: .skippedUnavailable,
                    isProcessTrusted: true,
                    inspectedElementCount: 0,
                    focusedElement: nil,
                    elements: [],
                    violations: [],
                    axErrorCode: AXError.noValue.rawValue
                )
            }
        }

        var queue: [(AXUIElement, Int)] = roots.map { ($0, 0) }
        var head = 0
        while head < queue.count && collected.count < maxNodes {
            let (el, depth) = queue[head]
            head += 1
            let snap = snapshot(of: el)
            collected.append(snap)
            if depth < maxDepth {
                let kids = copyElementArrayAttribute(el, kAXChildrenAttribute as CFString)
                for kid in kids {
                    if queue.count >= maxNodes * 2 { break }
                    queue.append((kid, depth + 1))
                }
            }
        }

        return evaluate(
            elements: collected,
            focusedElement: focusedSnapshot,
            requiredIdentifiers: requiredIdentifiers,
            requiredRoles: requiredRoles,
            forbiddenValueSubstrings: forbiddenValueSubstrings,
            expectedFocusedIdentifier: expectedFocusedIdentifier,
            isProcessTrusted: true
        )
    }

    /// Pure contract evaluator over captured `AXProcessElementSnapshot` nodes (deterministic in CI).
    public static func evaluate(
        elements: [AXProcessElementSnapshot],
        focusedElement: AXProcessElementSnapshot? = nil,
        requiredIdentifiers: [String] = [],
        requiredRoles: [String] = [],
        forbiddenValueSubstrings: [String] = [],
        expectedFocusedIdentifier: String? = nil,
        isProcessTrusted: Bool = true
    ) -> AXProcessAuditResult {
        var violations: [String] = []
        let presentIDs = Set(elements.compactMap(\.identifier))
        let presentRoles = Set(elements.map(\.role))

        for reqID in requiredIdentifiers where !presentIDs.contains(reqID) {
            violations.append("Missing required live AX identifier '\(reqID)' in AXUIElement IPC tree.")
        }
        for reqRole in requiredRoles where !presentRoles.contains(reqRole) {
            violations.append("Missing required live AX role '\(reqRole)' in AXUIElement IPC tree.")
        }
        if let expectedFocus = expectedFocusedIdentifier {
            if focusedElement?.identifier != expectedFocus {
                violations.append("Expected live AX focused identifier '\(expectedFocus)', got '\(focusedElement?.identifier ?? "<nil>")'.")
            }
        }
        if !forbiddenValueSubstrings.isEmpty {
            for el in elements {
                guard let val = el.value, !val.isEmpty else { continue }
                for secret in forbiddenValueSubstrings where !secret.isEmpty && val.contains(secret) {
                    violations.append("Secure redaction leak: forbidden substring appeared in live AXValue of '\(el.identifier ?? el.role)'.")
                }
            }
        }

        return AXProcessAuditResult(
            status: violations.isEmpty ? .passed : .failed,
            isProcessTrusted: isProcessTrusted,
            inspectedElementCount: elements.count,
            focusedElement: focusedElement,
            elements: elements,
            violations: violations
        )
    }

    // MARK: - Low-Level AXUIElement Helpers

    private static func snapshot(of element: AXUIElement) -> AXProcessElementSnapshot {
        let role = copyStringAttribute(element, kAXRoleAttribute as CFString) ?? "AXUnknown"
        let subrole = copyStringAttribute(element, kAXSubroleAttribute as CFString)
        let title = copyStringAttribute(element, kAXTitleAttribute as CFString)
            ?? copyStringAttribute(element, kAXDescriptionAttribute as CFString)
        let identifier = copyStringAttribute(element, kAXIdentifierAttribute as CFString)
        let value = copyValueString(element)
        let enabled = copyBoolAttribute(element, kAXEnabledAttribute as CFString)
        let focused = copyBoolAttribute(element, kAXFocusedAttribute as CFString)
        let frame = copyFrame(element)
        let childCount = copyElementArrayAttribute(element, kAXChildrenAttribute as CFString).count

        return AXProcessElementSnapshot(
            role: role,
            subrole: subrole,
            title: title,
            identifier: identifier,
            value: value,
            isEnabled: enabled,
            isFocused: focused,
            frameScreen: frame,
            childCount: childCount
        )
    }

    private static func copyStringAttribute(_ element: AXUIElement, _ attr: CFString) -> String? {
        var raw: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr, &raw)
        guard err == .success, let value = raw else { return nil }
        return value as? String
    }

    private static func copyValueString(_ element: AXUIElement) -> String? {
        var raw: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &raw)
        guard err == .success, let value = raw else { return nil }
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    private static func copyBoolAttribute(_ element: AXUIElement, _ attr: CFString) -> Bool? {
        var raw: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr, &raw)
        guard err == .success, let value = raw else { return nil }
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        return nil
    }

    private static func copyElementAttribute(_ element: AXUIElement, _ attr: CFString) -> AXUIElement? {
        var raw: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr, &raw)
        guard err == .success, let value = raw, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func copyElementArrayAttribute(_ element: AXUIElement, _ attr: CFString) -> [AXUIElement] {
        var raw: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr, &raw)
        guard err == .success, let arr = raw as? [Any] else { return [] }
        return arr.compactMap { item in
            let ref = item as AnyObject
            guard CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
            return (ref as! AXUIElement)
        }
    }

    private static func copyFrame(_ element: AXUIElement) -> CGRect? {
        var posRaw: CFTypeRef?
        var sizeRaw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRaw) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRaw) == .success,
              let posVal = posRaw, CFGetTypeID(posVal) == AXValueGetTypeID(),
              let sizeVal = sizeRaw, CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz) else {
            return nil
        }
        return CGRect(origin: pt, size: sz)
    }
}

public extension TestHarness {
    /// Audits the current process's live `AXUIElement` IPC tree via `ZeroKitAXProcessProbe`.
    /// When the canvas view is not yet hosted in a window, temporarily mounts it in an offscreen
    /// `NSWindow` for the duration of the IPC probe so macOS Accessibility can inspect its children.
    func auditLiveAXProcess(
        requiredIdentifiers: [String] = [],
        requiredRoles: [String] = [],
        forbiddenValueSubstrings: [String] = [],
        expectedFocusedIdentifier: String? = nil,
        requireTrusted: Bool = false,
        maxDepth: Int = 8,
        maxNodes: Int = 256
    ) -> AXProcessAuditResult {
        _ = try? renderFrame()
        let app = NSApplication.shared
        if app.activationPolicy() == .prohibited {
            app.setActivationPolicy(.accessory)
        }
        var tempWindow: NSWindow?
        let priorFrame = canvasView.frame
        if canvasView.window == nil {
            let win = NSWindow(
                contentRect: CGRect(x: -10000, y: -10000, width: max(320, priorFrame.width), height: max(240, priorFrame.height)),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            win.title = "ZeroKitAXProbeHost"
            win.contentView = canvasView
            win.orderBack(nil)
            tempWindow = win
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        defer {
            if let win = tempWindow {
                win.orderOut(nil)
                win.contentView = nil
                canvasView.frame = priorFrame
            }
        }
        return ZeroKitAXProcessProbe.auditCurrentProcess(
            requiredIdentifiers: requiredIdentifiers,
            requiredRoles: requiredRoles,
            forbiddenValueSubstrings: forbiddenValueSubstrings,
            expectedFocusedIdentifier: expectedFocusedIdentifier,
            requireTrusted: requireTrusted,
            maxDepth: maxDepth,
            maxNodes: maxNodes
        )
    }
}
#endif
