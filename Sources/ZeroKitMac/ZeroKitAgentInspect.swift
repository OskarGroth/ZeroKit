#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers
import ZeroKitCore

/// Universal headless AI-agent visual & semantic inspector shipped inside `ZeroKitMac`.
///
/// Any macOS ZeroKit application can enable `--agent-inspect` in one line inside `main.swift`:
/// ```swift
/// if ZeroKitAgentInspect.runIfRequested(makeController: { AppController() }) { exit(0) }
/// ```
///
/// Supported CLI flags:
/// - `--agent-inspect`: Activates headless 2x Retina inspection & exits without opening a window.
/// - `--size WxH`: Sets logical viewport size in points (default `1120x740`, minimum `320x240`).
/// - `--scale S`: Sets Retina backing scale override (default `2.0`, clamped `1.0...3.0`).
/// - `--light` / `--dark`: Sets explicit light or dark appearance (disables system appearance following).
/// - `--screenshot /path/to/out.png`: Saves the final 2x Retina Display P3 PNG screenshot.
/// - `--actions '<json>'`: Executes a deterministic sequence of UI actions (`step`, `click`, `diagnose_click`,
///   `hover`, `drag`, `scroll`, `key`, `type`, `resize`, `record`, plus app-specific custom actions).
///   `drag` starts at `id` or `fromX`/`fromY` and ends at `toX`/`toY` or `dx`/`dy`; it reports `"accepted": false` and
///   fails when the controller does not claim the pointer-down. Every `actionLog` entry whose action altered a region's
///   `value`, `isSelected` or `isFocused` lists them under `changes`, with secure values masked.
/// - `--view full|reading|navigation`: Selects report verbosity (`full` default; `navigation` emits compact
///   interactive elements only; `reading` adds visible text/heading nodes, omitting raw hit/AX trees).
/// - `--assert-invariants`: Exits with status `1` if any invariant check fails (blank framebuffer, empty
///   accessibility tree, ghost-click occlusion, failed action, or CPU encode over 120 Hz budget).
@MainActor
public enum ZeroKitAgentInspect {
    public typealias HeadlessSnapshot = (image: CGImage, scene: RenderScene, metrics: PerfMetrics)

    public enum InspectViewMode: String, CaseIterable, Equatable, Sendable {
        case full
        case reading
        case navigation
    }

    public enum InspectError: Error, CustomStringConvertible {
        case metalUnavailable
        case invalidActionsJSON(String)
        case custom(String)

        public var description: String {
            switch self {
            case .metalUnavailable:
                return "No Metal GPU device available for headless inspection."
            case .invalidActionsJSON(let msg):
                return "Invalid --actions JSON: \(msg)"
            case .custom(let msg):
                return msg
            }
        }
    }

    @MainActor
    public struct ActionContext {
        public let canvas: ZeroKitCanvasView
        public let controller: ZeroKitPageController
        public var snapshot: HeadlessSnapshot
        public var simTime: CFTimeInterval
        public var recordFrameIndex: Int
        public let defaultScale: Float

        public mutating func writeFramePNG(_ image: CGImage, to directory: String) throws {
            let fm = FileManager.default
            if !fm.fileExists(atPath: directory) {
                try fm.createDirectory(atPath: directory, withIntermediateDirectories: true)
            }
            let path = String(format: "%@/frame_%05d.png", directory, recordFrameIndex)
            let safeImage = try ZeroKitAgentInspect.redactScreenshotIfNeeded(image, scene: snapshot.scene)
            try ZeroKitAgentInspect.savePNG(safeImage, to: URL(fileURLWithPath: path))
            recordFrameIndex += 1
        }
    }

    public struct InspectResult {
        public let report: [String: Any]
        public let jsonData: Data
        public let allInvariantsPassed: Bool
        public let finalSnapshot: HeadlessSnapshot
    }

    public struct SceneSpec {
        public let name: String
        public let defaultSize: CGSize
        public let defaultScale: Float
        public let makeCanvas: ((NSRect, MTLDevice) throws -> ZeroKitCanvasView)?
        public let makeController: () throws -> ZeroKitPageController
        public let configure: ((ZeroKitCanvasView, ZeroKitPageController, [String]) throws -> Void)?
        public let customAction: ((String, [String: Any], inout ActionContext) throws -> [String: Any]?)?
        public let extraReport: ((ZeroKitCanvasView, ZeroKitPageController, HeadlessSnapshot, [[String: Any]]) -> (fields: [String: Any], checks: [[String: Any]]))?

        public init(
            name: String,
            defaultSize: CGSize = CGSize(width: 1120, height: 740),
            defaultScale: Float = 2.0,
            makeCanvas: ((NSRect, MTLDevice) throws -> ZeroKitCanvasView)? = nil,
            makeController: @escaping () throws -> ZeroKitPageController,
            configure: ((ZeroKitCanvasView, ZeroKitPageController, [String]) throws -> Void)? = nil,
            customAction: ((String, [String: Any], inout ActionContext) throws -> [String: Any]?)? = nil,
            extraReport: ((ZeroKitCanvasView, ZeroKitPageController, HeadlessSnapshot, [[String: Any]]) -> (fields: [String: Any], checks: [[String: Any]]))? = nil
        ) {
            self.name = name
            self.defaultSize = defaultSize
            self.defaultScale = defaultScale
            self.makeCanvas = makeCanvas
            self.makeController = makeController
            self.configure = configure
            self.customAction = customAction
            self.extraReport = extraReport
        }
    }

    public struct MultiSceneInspectResult {
        public let sceneResults: [String: InspectResult]
        public let report: [String: Any]
        public let jsonData: Data
        public let allInvariantsPassed: Bool
    }

    /// Returns `true` when `--agent-inspect` is present in `arguments`.
    public static func shouldRun(arguments: [String] = CommandLine.arguments) -> Bool {
        arguments.contains("--agent-inspect")
    }

    /// Extracts the value immediately following `flag` in `arguments`, if present.
    public static func argumentValue(_ flag: String, in arguments: [String]) -> String? {
        guard let idx = arguments.firstIndex(of: flag), idx + 1 < arguments.count else { return nil }
        return arguments[idx + 1]
    }

    /// Writes a `CGImage` to disk as a PNG file (creating parent directories automatically).
    public nonisolated static func savePNG(_ image: CGImage, to url: URL) throws {
        let fm = FileManager.default
        let parent = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw InspectError.custom("Unable to create PNG destination at \(url.path)")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw InspectError.custom("Unable to finalize PNG output at \(url.path)")
        }
    }

    /// Samples a rendered framebuffer to verify it is non-blank (non-zero alpha and visible luminance variance).
    public nonisolated static func verifyNonBlankFramebuffer(_ image: CGImage) -> (passed: Bool, lumaRange: Double) {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return (false, 0) }
        let sampleW = min(64, w)
        let sampleH = min(64, h)
        var buf = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
        guard let ctx = CGContext(
            data: &buf,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return (false, 0) }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
        var minLuma = 255.0
        var maxLuma = 0.0
        var nonZeroAlpha = 0
        for i in stride(from: 0, to: buf.count, by: 4) {
            let a = buf[i + 3]
            if a > 0 { nonZeroAlpha += 1 }
            let luma = 0.2126 * Double(buf[i]) + 0.7152 * Double(buf[i + 1]) + 0.0722 * Double(buf[i + 2])
            if luma < minLuma { minLuma = luma }
            if luma > maxLuma { maxLuma = luma }
        }
        let range = max(0, maxLuma - minLuma)
        return (nonZeroAlpha > 0 && range >= 4.0, (range * 10).rounded() / 10)
    }

    /// Overlays opaque redaction bars onto any `redactInInspector` field (including transformed `withRigidBody`
    /// bounds and `withHitsDisabled` dismissal frames recorded in `scene.inspectorRedactedRectsPt`) before
    /// exporting inspector PNG screenshots or recordings. Fails closed (throws) if bitmap redaction fails.
    public static func redactScreenshotIfNeeded(_ image: CGImage, scene: RenderScene) throws -> CGImage {
        var rectsPt: [CGRect] = scene.inspectorRedactedRectsPt
        for r in scene.hitRegions where r.redactInInspector {
            let bounds = r.screenBoundingRectPt
            let clipped = r.clipRectPt.map { bounds.intersection($0) } ?? bounds
            if !clipped.isNull && clipped.width > 0.5 && clipped.height > 0.5 {
                rectsPt.append(clipped)
            }
        }
        guard !rectsPt.isEmpty else { return image }
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else {
            throw InspectError.custom("Cannot redact screenshot with invalid image dimensions (\(w)x\(h)).")
        }
        let cs = image.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            throw InspectError.custom("Failed to allocate bitmap context for inspector screenshot redaction.")
        }
        cg.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let s = CGFloat(max(0.5, scene.scale))
        cg.setFillColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
        for rect in rectsPt {
            let pxRect = CGRect(
                x: floor(rect.minX * s),
                y: floor(CGFloat(h) - rect.maxY * s),
                width: ceil(rect.width * s),
                height: ceil(rect.height * s)
            )
            cg.fill(pxRect)
        }
        guard let redacted = cg.makeImage() else {
            throw InspectError.custom("Failed to materialize redacted inspector screenshot.")
        }
        return redacted
    }

    /// Runs headless inspection programmatically and returns the structured JSON report + final snapshot
    /// without terminating the host process (ideal for unit tests and embedded tooling).
    public static func inspect(
        arguments: [String] = CommandLine.arguments,
        defaultSize: CGSize = CGSize(width: 1120, height: 740),
        defaultScale: Float = 2.0,
        device: MTLDevice? = nil,
        makeCanvas: ((NSRect, MTLDevice) throws -> ZeroKitCanvasView)? = nil,
        makeController: () throws -> ZeroKitPageController,
        configure: ((ZeroKitCanvasView, ZeroKitPageController, [String]) throws -> Void)? = nil,
        customAction: ((String, [String: Any], inout ActionContext) throws -> [String: Any]?)? = nil,
        extraReport: ((ZeroKitCanvasView, ZeroKitPageController, HeadlessSnapshot, [[String: Any]]) -> (fields: [String: Any], checks: [[String: Any]]))? = nil
    ) throws -> InspectResult {
        let isLight = arguments.contains("--light")
        let screenshotPath = argumentValue("--screenshot", in: arguments)
        let actionsJSON = argumentValue("--actions", in: arguments)
        let hoverFlag = argumentValue("--hover", in: arguments)
        let viewMode: InspectViewMode
        if let rawView = argumentValue("--view", in: arguments) {
            guard let parsed = InspectViewMode(rawValue: rawView.lowercased()) else {
                throw InspectError.custom("Invalid --view '\(rawView)'. Expected one of: full, reading, navigation.")
            }
            viewMode = parsed
        } else {
            viewMode = .full
        }

        var vpW = min(8192, max(320, defaultSize.width.isFinite ? defaultSize.width : 1120))
        var vpH = min(8192, max(240, defaultSize.height.isFinite ? defaultSize.height : 740))
        if let sz = argumentValue("--size", in: arguments) {
            let parts = sz.lowercased().split(separator: "x")
            if parts.count == 2,
               let w = Double(parts[0]), let h = Double(parts[1]),
               w.isFinite, h.isFinite, w >= 320, h >= 240, w <= 8192, h <= 8192 {
                vpW = CGFloat(w)
                vpH = CGFloat(h)
            }
        }
        var captureScale = max(1.0, min(3.0, defaultScale.isFinite ? defaultScale : 2.0))
        if let scaleStr = argumentValue("--scale", in: arguments), let s = Float(scaleStr), s.isFinite {
            captureScale = max(1.0, min(3.0, s))
        }

        func finiteDouble(_ value: Any?, min lo: Double = -1e6, max hi: Double = 1e6) -> Double? {
            guard let v = value as? Double, v.isFinite, v >= lo, v <= hi else { return nil }
            return v
        }

        guard let resolvedDevice = device ?? MTLCreateSystemDefaultDevice() else {
            throw InspectError.metalUnavailable
        }
        let canvasFrame = NSRect(x: 0, y: 0, width: vpW, height: vpH)
        let canvas: ZeroKitCanvasView
        if let makeCanvas {
            canvas = try makeCanvas(canvasFrame, resolvedDevice)
            if canvas.frame != canvasFrame {
                canvas.frame = canvasFrame
            }
        } else {
            canvas = try ZeroKitCanvasView(frame: canvasFrame, device: resolvedDevice)
        }
        // Warm common Metal PSOs before the initial measured snapshot so cold binary-archive misses
        // on clean CI machines never trip the 120 Hz steady-state CPU encode budget invariant.
        let res = canvas.compositor.resources
        _ = res.backdropPipeline
        _ = res.uiPipeline
        _ = res.uiSolidPipeline
        _ = res.glyphPipeline
        _ = res.cardPipeline
        _ = res.blitPipeline
        _ = res.appleBlurCopyPipeline
        _ = res.appleBlurDownsamplePipeline
        _ = res.scrollEdgePocketPipeline
        let controller = try makeController()
        canvas.controller = controller
        canvas.followSystemAppearance = false
        canvas.isLightMode = isLight

        if let configure {
            try configure(canvas, controller, arguments)
        }

        // Perform one warmup capture so cold CoreText/Metal state caches do not distort the steady-state
        // initial CPU encode measurement on clean CI VMs.
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: captureScale, timeOverride: 1.0)
        var actionCtx = ActionContext(
            canvas: canvas,
            controller: controller,
            snapshot: try canvas.captureHeadlessSnapshot(scaleOverride: captureScale, timeOverride: 1.0),
            simTime: 1.0,
            recordFrameIndex: 0,
            defaultScale: captureScale
        )

        var actionLog: [[String: Any]] = []
        var failedDiagnoses: [[String: Any]] = []
        var failedActions: [[String: Any]] = []

        var parsedActions: [[String: Any]] = []
        if let actionsJSON {
            guard let data = actionsJSON.data(using: .utf8),
                  let parsed = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw InspectError.invalidActionsJSON("Expected a JSON array of action objects.")
            }
            parsedActions = parsed
        }
        if let hoverFlag, !hoverFlag.isEmpty {
            let coords = hoverFlag.split(separator: ",")
            if coords.count == 2, let hx = Double(coords[0]), let hy = Double(coords[1]), hx.isFinite, hy.isFinite {
                parsedActions.append(["op": "hover", "x": hx, "y": hy])
            } else {
                parsedActions.append(["op": "hover", "id": hoverFlag])
            }
        }

        var knownSensitiveRegionIDs = Set<String>()
        func recordSensitiveRegions(from scene: RenderScene) {
            knownSensitiveRegionIDs.formUnion(scene.inspectorRedactedRegionIDs)
            for r in scene.hitRegions where r.isSecure || r.redactInInspector {
                knownSensitiveRegionIDs.insert(r.id)
                knownSensitiveRegionIDs.insert(r.actionID)
            }
            // An editor can be secure through its input context alone, with an unflagged hit region.
            if let input = controller.activeTextInputContext, input.isSecure || input.redactInInspector {
                knownSensitiveRegionIDs.insert(input.id)
            }
            if let delegate = controller.textInputDelegate, delegate.isSecure {
                if let id = delegate.activeTextRegionID {
                    knownSensitiveRegionIDs.insert(id)
                } else {
                    // Fail closed when a secure delegate does not declare its region ID: mask active/focused + text-input regions.
                    if let activeID = controller.activeTextInputContext?.id {
                        knownSensitiveRegionIDs.insert(activeID)
                    }
                    if let focusedID = canvas.focusedElementID {
                        knownSensitiveRegionIDs.insert(focusedID)
                    }
                    for r in scene.hitRegions where r.isFocused || r.role == .textField || r.role == .textArea || r.role == .searchField {
                        knownSensitiveRegionIDs.insert(r.id)
                        knownSensitiveRegionIDs.insert(r.actionID)
                    }
                }
            }
        }
        func captureAndRecord(scale: Float, time: Float) throws -> HeadlessSnapshot {
            let s = try canvas.captureHeadlessSnapshot(scaleOverride: scale, timeOverride: time)
            recordSensitiveRegions(from: s.scene)
            return s
        }
        recordSensitiveRegions(from: actionCtx.snapshot.scene)

        func isRegionIDSecure(_ candidateID: String, in scene: RenderScene) -> Bool {
            // Fail closed: any matching id OR actionID flagged `isSecure` or `redactInInspector` enforces redaction.
            if scene.hitRegions.contains(where: { ($0.id == candidateID || $0.actionID == candidateID) && ($0.isSecure || $0.redactInInspector) }) {
                return true
            }
            return knownSensitiveRegionIDs.contains(candidateID)
        }

        /// Whether `r` must be masked: flagged itself, or known by id or actionID to have held a secret earlier in the run.
        func isSensitive(_ r: HitRegion) -> Bool {
            r.isSecure || r.redactInInspector || knownSensitiveRegionIDs.contains(r.id) || knownSensitiveRegionIDs.contains(r.actionID)
        }

        func isActiveInputSecure(scene: RenderScene) -> Bool {
            if let activeCtx = controller.activeTextInputContext, activeCtx.isSecure || activeCtx.redactInInspector {
                return true
            }
            if controller.textInputDelegate?.isSecure == true {
                return true
            }
            if let delegateRegionID = controller.textInputDelegate?.activeTextRegionID,
               isRegionIDSecure(delegateRegionID, in: scene) {
                return true
            }
            if let activeID = controller.activeTextInputContext?.id,
               isRegionIDSecure(activeID, in: scene) {
                return true
            }
            if let focusedID = canvas.focusedElementID,
               isRegionIDSecure(focusedID, in: scene) {
                return true
            }
            return false
        }

        func maskedSecureValue(_ raw: String, isSecure: Bool) -> String {
            guard isSecure, !raw.isEmpty else { return raw }
            return String(repeating: "•", count: raw.count)
        }

        func escapeCompactField(_ s: String, trim: Bool) -> String {
            let base = trim ? s.trimmingCharacters(in: .whitespacesAndNewlines) : s
            var out = String()
            out.reserveCapacity(base.utf8.count)
            for scalar in base.unicodeScalars {
                switch scalar {
                case "%": out.append("%25")
                case "|": out.append("%7C")
                case "\n": out.append("%0A")
                case "\r": out.append("%0D")
                default: out.unicodeScalars.append(scalar)
                }
            }
            return out
        }

        func compactElementRow(for r: HitRegion) -> String {
            let redacted = isSensitive(r)
            let safeVal = maskedSecureValue(r.value ?? "", isSecure: redacted)
            var flags: [String] = []
            if !r.isEnabled { flags.append("disabled") }
            if r.isSelected { flags.append("selected") }
            if r.isSecure { flags.append("secure") }
            if r.redactInInspector || (redacted && !r.isSecure) { flags.append("redacted") }
            if r.isInvalid { flags.append("invalid") }
            if let exp = r.isExpanded { flags.append(exp ? "expanded" : "collapsed") }
            if !redacted, let nv = r.numericValue { flags.append(String(format: "num=%.2f", nv)) }
            let flagStr = flags.joined(separator: ",")
            return "\(escapeCompactField(r.id, trim: false))|\(r.role.rawValue)|\(escapeCompactField(r.label, trim: true))|\(escapeCompactField(safeVal, trim: true))|\(flagStr)"
        }

        func isRegionVisibleForProjection(_ r: HitRegion, in scene: RenderScene) -> Bool {
            if let minZ = canvas.activeModalMinZOrder, r.zOrder < minZ { return false }
            return RenderScene.visibleClickPoint(for: r, in: scene.viewportPt) != nil
        }

        /// Visible, unoccluded point for `hover` or `drag` on a region ID, or `nil` after logging why it was refused.
        func resolvePointerTarget(op: String, id: String) -> (region: HitRegion, point: CGPoint)? {
            let scene = actionCtx.snapshot.scene
            let candidates = canvas.activeModalMinZOrder.map { minZ in scene.hitRegions.filter { $0.zOrder >= minZ } } ?? scene.hitRegions
            func refuse(_ reason: String, _ code: RenderScene.AgentRefusalCode, extra: [String: Any] = [:]) {
                let rec: [String: Any] = ["op": op, "target": id, "ok": false, "reason": reason, "errorCode": code.rawValue]
                    .merging(extra) { current, _ in current }
                actionLog.append(rec)
                failedActions.append(rec)
            }
            switch RenderScene.resolveTarget(in: candidates, id: id) {
            case .resolved(let region, let index):
                guard let point = RenderScene.visibleClickPoint(for: region, in: scene.viewportPt) else {
                    refuse("clippedOutOfViewport", .elementNotHittable)
                    return nil
                }
                let diag = RenderScene.diagnoseClick(in: candidates, at: point, intendedTargetIndex: index)
                guard diag.reachable else {
                    refuse(diag.reason, diag.refusalCode ?? .elementNotHittable)
                    return nil
                }
                return (region, point)
            case .ambiguous(let count, let matchedIDs):
                refuse("ambiguousElement", .ambiguousElement, extra: ["matchCount": count, "matchedIDs": matchedIDs])
            case .notFound:
                refuse(op == "hover" ? "invalidHoverTarget" : "targetNotInScene", .elementNotFound)
            }
            return nil
        }

        /// Per-region `value` / `isSelected` / `isFocused` differences between two scenes.
        ///
        /// `from` and `to` are both masked when the region is sensitive in either scene, and for every region when
        /// `inputWasSecure`, since a secret being edited can also be mirrored into an unflagged region.
        func semanticChanges(from before: RenderScene, to after: RenderScene, inputWasSecure: Bool) -> [[String: Any]] {
            let previous = Dictionary(before.hitRegions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<String>()
            return after.hitRegions.compactMap { new in
                guard seen.insert(new.id).inserted, let old = previous[new.id] else { return nil }
                var change: [String: Any] = [:]
                if old.value != new.value {
                    let redacted = inputWasSecure || [before, after].contains { scene in
                        [new.id, old.actionID, new.actionID].contains { isRegionIDSecure($0, in: scene) }
                    }
                    change["value"] = [
                        "from": maskedSecureValue(old.value ?? "", isSecure: redacted),
                        "to": maskedSecureValue(new.value ?? "", isSecure: redacted)
                    ]
                    if redacted { change["redacted"] = true }
                }
                if old.isSelected != new.isSelected { change["isSelected"] = ["from": old.isSelected, "to": new.isSelected] }
                if old.isFocused != new.isFocused { change["isFocused"] = ["from": old.isFocused, "to": new.isFocused] }
                guard !change.isEmpty else { return nil }
                change["id"] = new.id
                return change
            }
        }

        // Guard against typing secrets into a stale previously-focused non-secure editor after a refused secure-field click.
        var lastClickRefusedSecureTarget = false

        if !parsedActions.isEmpty {
            for act in parsedActions {
                let op = (act["op"] as? String ?? "").lowercased()
                let sceneBefore = actionCtx.snapshot.scene
                let inputSecureBefore = isActiveInputSecure(scene: sceneBefore)
                let logCountBefore = actionLog.count
                defer {
                    if actionLog.count > logCountBefore, actionLog[actionLog.count - 1]["changes"] == nil {
                        let sceneAfter = actionCtx.snapshot.scene
                        let changes = semanticChanges(
                            from: sceneBefore, to: sceneAfter,
                            inputWasSecure: inputSecureBefore || isActiveInputSecure(scene: sceneAfter)
                        )
                        if !changes.isEmpty { actionLog[actionLog.count - 1]["changes"] = changes }
                    }
                }
                if let customAction, let customResult = try customAction(op, act, &actionCtx) {
                    recordSensitiveRegions(from: actionCtx.snapshot.scene)
                    actionLog.append(customResult)
                    if (customResult["ok"] as? Bool) == false {
                        failedActions.append(customResult)
                    }
                    continue
                }

                switch op {
                case "record":
                    guard let dir = act["dir"] as? String, !dir.isEmpty else {
                        let rec: [String: Any] = ["op": "record", "ok": false, "reason": "missingDir", "errorCode": RenderScene.AgentRefusalCode.invalidArguments.rawValue]
                        actionLog.append(rec)
                        failedActions.append(rec)
                        continue
                    }
                    let frames = max(1, min(1800, act["frames"] as? Int ?? 60))
                    let dt = Float(finiteDouble(act["dt"], min: 1e-4, max: 1.0) ?? (1.0 / 30.0))
                    let recScale = Float(finiteDouble(act["scale"], min: 1.0, max: 3.0) ?? Double(captureScale))
                    let fromX = finiteDouble(act["fromX"])
                    let fromY = finiteDouble(act["fromY"])
                    let toX = finiteDouble(act["toX"])
                    let toY = finiteDouble(act["toY"])
                    for f in 0..<frames {
                        let u = frames > 1 ? Double(f) / Double(frames - 1) : 1.0
                        let smooth = u * u * (3.0 - 2.0 * u)
                        if let fx = fromX, let fy = fromY, let tx = toX, let ty = toY {
                            let pt = CGPoint(x: fx + (tx - fx) * smooth, y: fy + (ty - fy) * smooth)
                            let hit = actionCtx.snapshot.scene.hitTest(pointPt: pt, minZOrder: canvas.activeModalMinZOrder)
                            canvas.setSyntheticPointer(pt, hoveredID: hit?.actionID)
                            controller.handleHover(id: hit?.actionID, pointerPt: pt)
                        }
                        actionCtx.simTime += Double(dt)
                        _ = controller.step(dt: dt, viewportPt: canvas.bounds.size, now: actionCtx.simTime)
                        actionCtx.snapshot = try captureAndRecord(scale: recScale, time: Float(actionCtx.simTime))
                        try actionCtx.writeFramePNG(actionCtx.snapshot.image, to: dir)
                    }
                    actionLog.append(["op": "record", "frames": frames, "totalFrames": actionCtx.recordFrameIndex, "ok": true])

                case "hover":
                    if let clear = act["clear"] as? Bool, clear {
                        canvas.setSyntheticPointer(nil, hoveredID: nil)
                        controller.handleHover(id: nil, pointerPt: nil)
                    } else if let x = finiteDouble(act["x"]), let y = finiteDouble(act["y"]) {
                        let pt = CGPoint(x: x, y: y)
                        let hit = actionCtx.snapshot.scene.hitTest(pointPt: pt, minZOrder: canvas.activeModalMinZOrder)
                        canvas.setSyntheticPointer(pt, hoveredID: hit?.actionID)
                        controller.handleHover(id: hit?.actionID, pointerPt: pt)
                    } else if let targetID = act["id"] as? String {
                        guard let target = resolvePointerTarget(op: op, id: targetID) else { continue }
                        canvas.setSyntheticPointer(target.point, hoveredID: target.region.actionID)
                        controller.handleHover(id: target.region.actionID, pointerPt: target.point)
                    } else {
                        let rec: [String: Any] = [
                            "op": "hover",
                            "ok": false,
                            "reason": "invalidHoverTarget",
                            "errorCode": RenderScene.AgentRefusalCode.invalidArguments.rawValue
                        ]
                        actionLog.append(rec)
                        failedActions.append(rec)
                        continue
                    }
                    actionCtx.snapshot = try captureAndRecord(scale: captureScale, time: Float(actionCtx.simTime))
                    actionLog.append(["op": "hover", "ok": true])

                case "drag":
                    var startPt: CGPoint?
                    if let targetID = act["id"] as? String {
                        guard let target = resolvePointerTarget(op: op, id: targetID) else { continue }
                        startPt = target.point
                    } else if let fx = finiteDouble(act["fromX"]), let fy = finiteDouble(act["fromY"]) {
                        startPt = CGPoint(x: fx, y: fy)
                    }
                    var endPt: CGPoint?
                    if let tx = finiteDouble(act["toX"]), let ty = finiteDouble(act["toY"]) {
                        endPt = CGPoint(x: tx, y: ty)
                    } else if let startPt, act["dx"] != nil || act["dy"] != nil {
                        endPt = CGPoint(x: startPt.x + (finiteDouble(act["dx"]) ?? 0), y: startPt.y + (finiteDouble(act["dy"]) ?? 0))
                    }
                    guard let startPt, let endPt else {
                        let rec: [String: Any] = ["op": "drag", "ok": false, "reason": "missingOrInvalidCoords", "errorCode": RenderScene.AgentRefusalCode.invalidArguments.rawValue]
                        actionLog.append(rec)
                        failedActions.append(rec)
                        continue
                    }
                    let frames = max(2, min(600, act["frames"] as? Int ?? 30))
                    let dt = Float(finiteDouble(act["dt"], min: 1e-4, max: 1.0) ?? (1.0 / 30.0))
                    let dir = act["dir"] as? String
                    let recScale = Float(finiteDouble(act["scale"], min: 1.0, max: 3.0) ?? Double(captureScale))
                    canvas.setSyntheticPointer(startPt, hoveredID: nil)
                    guard controller.handlePointerDown(pointPt: startPt, clickCount: 1, modifiers: []) else {
                        actionCtx.snapshot = try captureAndRecord(scale: captureScale, time: Float(actionCtx.simTime))
                        let rec: [String: Any] = [
                            "op": "drag",
                            "ok": false,
                            "accepted": false,
                            "reason": "pointerDownNotAccepted",
                            "errorCode": RenderScene.AgentRefusalCode.elementNotHittable.rawValue
                        ]
                        actionLog.append(rec)
                        failedActions.append(rec)
                        continue
                    }
                    for f in 0..<frames {
                        let u = Double(f) / Double(frames - 1)
                        let smooth = u * u * (3.0 - 2.0 * u)
                        let pt = CGPoint(x: startPt.x + (endPt.x - startPt.x) * smooth, y: startPt.y + (endPt.y - startPt.y) * smooth)
                        canvas.setSyntheticPointer(pt, hoveredID: nil)
                        controller.handlePointerDrag(pointPt: pt)
                        actionCtx.simTime += Double(dt)
                        _ = controller.step(dt: dt, viewportPt: canvas.bounds.size, now: actionCtx.simTime)
                        actionCtx.snapshot = try captureAndRecord(scale: recScale, time: Float(actionCtx.simTime))
                        if let dir, !dir.isEmpty {
                            try actionCtx.writeFramePNG(actionCtx.snapshot.image, to: dir)
                        }
                    }
                    controller.handlePointerUp(pointPt: endPt)
                    actionCtx.snapshot = try captureAndRecord(scale: recScale, time: Float(actionCtx.simTime))
                    actionLog.append(["op": "drag", "frames": frames, "ok": true, "accepted": true])

                case "step":
                    let frames = max(1, min(600, act["frames"] as? Int ?? 1))
                    let dt = Float(finiteDouble(act["dt"], min: 1e-4, max: 1.0) ?? (1.0 / 120.0))
                    for _ in 0..<frames {
                        actionCtx.simTime += Double(dt)
                        _ = controller.step(dt: dt, viewportPt: canvas.bounds.size, now: actionCtx.simTime)
                    }
                    actionCtx.snapshot = try captureAndRecord(scale: captureScale, time: Float(actionCtx.simTime))
                    actionLog.append(["op": "step", "frames": frames, "dt": Double(dt), "ok": true])

                case "resize":
                    let nw = CGFloat(finiteDouble(act["width"], min: 320, max: 8192) ?? Double(canvas.bounds.width))
                    let nh = CGFloat(finiteDouble(act["height"], min: 240, max: 8192) ?? Double(canvas.bounds.height))
                    canvas.frame = NSRect(x: 0, y: 0, width: max(320, min(8192, nw)), height: max(240, min(8192, nh)))
                    actionCtx.snapshot = try captureAndRecord(scale: captureScale, time: Float(actionCtx.simTime))
                    actionLog.append(["op": "resize", "width": Double(canvas.bounds.width), "height": Double(canvas.bounds.height), "ok": true])

                case "scroll":
                    let dy = Float(finiteDouble(act["dy"]) ?? 0)
                    let dx = Float(finiteDouble(act["dx"]) ?? 0)
                    let zoneID = act["zoneID"] as? String ?? ""
                    if abs(dx) > 1e-4 {
                        controller.handleHorizontalScroll(zoneID: zoneID, deltaX: dx, phase: .began, momentumPhase: [], isPrecise: true, viewportPt: canvas.bounds.size)
                        controller.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, phase: .ended, momentumPhase: [], isPrecise: true, viewportPt: canvas.bounds.size)
                    }
                    if abs(dy) > 1e-4 || abs(dx) <= 1e-4 {
                        controller.handleVerticalScroll(deltaY: dy, phase: .began, momentumPhase: [], isPrecise: true, viewportPt: canvas.bounds.size)
                        controller.handleVerticalScroll(deltaY: 0, phase: .ended, momentumPhase: [], isPrecise: true, viewportPt: canvas.bounds.size)
                    }
                    actionCtx.snapshot = try captureAndRecord(scale: captureScale, time: Float(actionCtx.simTime))
                    actionLog.append(["op": "scroll", "dx": Double(dx), "dy": Double(dy), "ok": true])

                case "type":
                    guard let text = act["text"] as? String, !text.isEmpty else {
                        let rec: [String: Any] = [
                            "op": "type",
                            "ok": false,
                            "reason": "missingText",
                            "errorCode": RenderScene.AgentRefusalCode.invalidArguments.rawValue
                        ]
                        actionLog.append(rec)
                        failedActions.append(rec)
                        continue
                    }
                    if lastClickRefusedSecureTarget {
                        let rec: [String: Any] = [
                            "op": "type",
                            "ok": false,
                            "reason": "precedingSecureClickRefused",
                            "errorCode": RenderScene.AgentRefusalCode.targetCovered.rawValue
                        ]
                        actionLog.append(rec)
                        failedActions.append(rec)
                        continue
                    }
                    let secureBefore = isActiveInputSecure(scene: actionCtx.snapshot.scene)
                    if controller.activeTextInputContext != nil {
                        controller.mutateActiveTextEditor { ed in
                            ed.insertText(text)
                        }
                        actionCtx.snapshot = try captureAndRecord(scale: captureScale, time: Float(actionCtx.simTime))
                        let secure = secureBefore || isActiveInputSecure(scene: actionCtx.snapshot.scene)
                        var rec: [String: Any] = ["op": "type", "text": maskedSecureValue(text, isSecure: secure), "ok": true]
                        if secure { rec["redacted"] = true }
                        actionLog.append(rec)
                    } else if let textDel = controller.textInputDelegate {
                        textDel.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
                        actionCtx.snapshot = try captureAndRecord(scale: captureScale, time: Float(actionCtx.simTime))
                        let secure = secureBefore || isActiveInputSecure(scene: actionCtx.snapshot.scene)
                        var rec: [String: Any] = ["op": "type", "text": maskedSecureValue(text, isSecure: secure), "ok": true]
                        if secure { rec["redacted"] = true }
                        actionLog.append(rec)
                    } else {
                        // Never echo submitted text on failed typing: if a prior click on a secure field was refused,
                        // logging raw text here would leak secrets into stdout/logs.
                        let rec: [String: Any] = [
                            "op": "type",
                            "ok": false,
                            "reason": "noActiveTextEditor",
                            "errorCode": RenderScene.AgentRefusalCode.noActiveTextEditor.rawValue
                        ]
                        actionLog.append(rec)
                        failedActions.append(rec)
                    }

                case "key":
                    let keyName = (act["key"] as? String ?? "").lowercased()
                    var mods: KeyModifiers = []
                    if (act["cmd"] as? Bool) == true { mods.insert(.command) }
                    if (act["shift"] as? Bool) == true { mods.insert(.shift) }
                    if (act["option"] as? Bool) == true { mods.insert(.option) }
                    if (act["control"] as? Bool) == true || (act["ctrl"] as? Bool) == true { mods.insert(.control) }
                    guard let (keyCode, chars) = mapKeyName(keyName) else {
                        let rec: [String: Any] = [
                            "op": "key",
                            "key": keyName,
                            "ok": false,
                            "reason": "unsupportedKey",
                            "errorCode": RenderScene.AgentRefusalCode.invalidArguments.rawValue
                        ]
                        actionLog.append(rec)
                        failedActions.append(rec)
                        continue
                    }
                    let keyEvent = KeyEvent(keyCode: keyCode, characters: chars, charactersIgnoringModifiers: chars, modifiers: mods)
                    let activeTextBefore = controller.activeTextInputContext
                    let hasTextDelegate = (controller.textInputDelegate != nil)
                    var handled: Bool
                    if keyCode == 53 && (activeTextBefore != nil || hasTextDelegate) && canvas.hasMarkedText() {
                        canvas.setMarkedText(
                            "",
                            selectedRange: NSRange(location: 0, length: 0),
                            replacementRange: NSRange(location: NSNotFound, length: 0)
                        )
                        handled = true
                    } else {
                        handled = controller.handleKeyDown(keyEvent)
                    }
                    if !handled && keyCode == 48 {
                        let backward = mods.contains(.shift)
                        if let nextID = FocusCoordinator.nextTabFocus(
                            in: actionCtx.snapshot.scene,
                            currentID: canvas.focusedElementID,
                            backward: backward,
                            minZOrder: canvas.activeModalMinZOrder,
                            requireVisibleGeometry: true
                        ) {
                            canvas.setKeyboardFocus(to: nextID)
                            _ = canvas.scrollElementToVisible(id: nextID)
                            handled = true
                        }
                    }
                    if !handled, activeTextBefore == nil, !hasTextDelegate {
                        handled = canvas.roveFocus(with: keyEvent, in: actionCtx.snapshot.scene, now: actionCtx.simTime)
                    }
                    if !handled && (keyName == "return" || keyName == "enter" || keyName == "space"),
                       controller.activeTextInputContext == nil,
                       let fid = canvas.focusedElementID,
                       let region = actionCtx.snapshot.scene.hitRegions.first(where: { r in
                           guard r.id == fid && r.isEnabled else { return false }
                           if let minZ = canvas.activeModalMinZOrder, r.zOrder < minZ { return false }
                           return true
                       }) {
                        controller.handleAction(id: region.actionID, pointPt: region.screenCenterPt, modifiers: [], clickCount: 1)
                        handled = true
                    }
                    if !handled && (keyName == "return" || keyName == "enter") && controller.activeTextInputContext != nil {
                        controller.handleTextInputSubmit()
                        handled = true
                    }
                    actionCtx.snapshot = try captureAndRecord(scale: captureScale, time: Float(actionCtx.simTime))
                    if handled {
                        actionLog.append(["op": "key", "key": keyName, "ok": true, "handled": true])
                    } else {
                        let rec: [String: Any] = [
                            "op": "key",
                            "key": keyName,
                            "ok": false,
                            "handled": false,
                            "reason": "keyNotHandled",
                            "errorCode": RenderScene.AgentRefusalCode.keyNotHandled.rawValue
                        ]
                        actionLog.append(rec)
                        failedActions.append(rec)
                    }

                case "click", "diagnose_click":
                    let targetID = act["id"] as? String
                    let minZ = canvas.activeModalMinZOrder
                    let eligibleRegions = minZ.map { mz in actionCtx.snapshot.scene.hitRegions.filter { $0.zOrder >= mz } } ?? actionCtx.snapshot.scene.hitRegions
                    var resolvedRegion: HitRegion? = nil
                    var resolvedRegionIndex: Int? = nil
                    var clickPt: CGPoint? = nil
                    if let tid = targetID {
                        let region: HitRegion
                        switch RenderScene.resolveTarget(in: eligibleRegions, id: tid) {
                        case .resolved(let r, let idx):
                            region = r
                            resolvedRegionIndex = idx
                        case .ambiguous(let count, let matchedIDs):
                            if op == "click" && isRegionIDSecure(tid, in: actionCtx.snapshot.scene) {
                                lastClickRefusedSecureTarget = true
                            }
                            let rec: [String: Any] = [
                                "op": op,
                                "target": tid,
                                "ok": false,
                                "reason": "ambiguousElement",
                                "errorCode": RenderScene.AgentRefusalCode.ambiguousElement.rawValue,
                                "matchCount": count,
                                "matchedIDs": matchedIDs
                            ]
                            actionLog.append(rec)
                            failedDiagnoses.append(rec)
                            if op == "click" { failedActions.append(rec) }
                            continue
                        case .notFound:
                            if op == "click" && isRegionIDSecure(tid, in: actionCtx.snapshot.scene) {
                                lastClickRefusedSecureTarget = true
                            }
                            let rec: [String: Any] = [
                                "op": op,
                                "target": tid,
                                "ok": false,
                                "reason": "targetNotInScene",
                                "errorCode": RenderScene.AgentRefusalCode.elementNotFound.rawValue
                            ]
                            actionLog.append(rec)
                            failedDiagnoses.append(rec)
                            if op == "click" { failedActions.append(rec) }
                            continue
                        }
                        resolvedRegion = region
                        guard let visiblePt = RenderScene.visibleClickPoint(for: region, in: actionCtx.snapshot.scene.viewportPt) else {
                            if op == "click" && (region.isSecure || region.redactInInspector) {
                                lastClickRefusedSecureTarget = true
                            }
                            let rec: [String: Any] = [
                                "op": op,
                                "target": tid,
                                "ok": false,
                                "reason": "clippedOutOfViewport",
                                "errorCode": RenderScene.AgentRefusalCode.elementNotHittable.rawValue
                            ]
                            actionLog.append(rec)
                            failedDiagnoses.append(rec)
                            if op == "click" { failedActions.append(rec) }
                            continue
                        }
                        clickPt = visiblePt
                    } else if let x = finiteDouble(act["x"]), let y = finiteDouble(act["y"]) {
                        clickPt = CGPoint(x: x, y: y)
                    }
                    guard let pt = clickPt, pt.x.isFinite, pt.y.isFinite else {
                        let rec: [String: Any] = [
                            "op": op,
                            "target": targetID ?? "unknown",
                            "ok": false,
                            "reason": "missingOrInvalidPoint",
                            "errorCode": RenderScene.AgentRefusalCode.invalidArguments.rawValue
                        ]
                        actionLog.append(rec)
                        if op == "diagnose_click" {
                            failedDiagnoses.append(rec)
                        } else {
                            failedActions.append(rec)
                        }
                        continue
                    }
                    var diagDict: [String: Any] = [:]
                    var reachable = true
                    var refusalCode: String? = nil
                    if let targetIdx = resolvedRegionIndex {
                        let diag = RenderScene.diagnoseClick(in: eligibleRegions, at: pt, intendedTargetIndex: targetIdx)
                        reachable = diag.reachable
                        refusalCode = diag.refusalCode?.rawValue
                        diagDict = [
                            "target": diag.target,
                            "pointPt": diag.pointPt,
                            "visible": diag.visible,
                            "enabled": diag.enabled,
                            "reachable": diag.reachable,
                            "actualWinner": diag.actualWinner as Any,
                            "interceptedBy": diag.interceptedBy as Any,
                            "reason": diag.reason,
                            "candidateCount": diag.candidateCount
                        ]
                        if let rc = refusalCode {
                            diagDict["errorCode"] = rc
                        }
                        if !diag.reachable {
                            failedDiagnoses.append(diagDict)
                        }
                    }
                    if op == "click" && reachable {
                        let prevActiveTextID = controller.activeTextInputContext?.id
                        canvas.setKeyboardFocus(to: nil)
                        let hit = actionCtx.snapshot.scene.hitTest(pointPt: pt, minZOrder: minZ)
                        let consumed = controller.handlePointerDown(pointPt: pt, clickCount: 1, modifiers: [])
                        controller.handlePointerUp(pointPt: pt)
                        if consumed {
                            if let activeTextID = controller.activeTextInputContext?.id {
                                canvas.focusedElementID = activeTextID
                            }
                            if resolvedRegion != nil || hit != nil || controller.activeTextInputContext?.id != prevActiveTextID {
                                lastClickRefusedSecureTarget = false
                            }
                        } else if let hit {
                            canvas.focusedElementID = hit.id
                            controller.handleAction(id: hit.actionID, pointPt: pt, modifiers: [], clickCount: 1)
                            lastClickRefusedSecureTarget = false
                        }
                        actionCtx.snapshot = try captureAndRecord(scale: captureScale, time: Float(actionCtx.simTime))
                    } else if op == "click" && !reachable {
                        if resolvedRegion?.isSecure == true || resolvedRegion?.redactInInspector == true {
                            lastClickRefusedSecureTarget = true
                        }
                    }
                    var clickRec: [String: Any] = [
                        "op": op,
                        "target": targetID ?? String(format: "%.1f,%.1f", Double(pt.x), Double(pt.y)),
                        "ok": reachable,
                        "diagnostic": diagDict
                    ]
                    if let rc = refusalCode {
                        clickRec["errorCode"] = rc
                    }
                    if op == "click" && !reachable {
                        failedActions.append(clickRec)
                    }
                    actionLog.append(clickRec)

                default:
                    let rec: [String: Any] = [
                        "op": op,
                        "ok": false,
                        "reason": "unsupportedOp",
                        "errorCode": RenderScene.AgentRefusalCode.unsupportedOp.rawValue
                    ]
                    actionLog.append(rec)
                    failedActions.append(rec)
                }
            }
        }

        let snap = actionCtx.snapshot
        recordSensitiveRegions(from: snap.scene)
        if let screenshotPath {
            let safeImg = try Self.redactScreenshotIfNeeded(snap.image, scene: snap.scene)
            try savePNG(safeImg, to: URL(fileURLWithPath: screenshotPath))
        }

        // Query the canvas's real NSAccessibility bridge
        // (supports both leaf ZeroKitAXElement nodes AND ZeroKitAXContainerElement landmarks!)
        let axBridge = canvas.axBridge
        let axChildren: [Any] = axBridge.children()
        var axRoleSet = Set<String>()
        var axTotalNodeCount = 0
        func serializeAX(_ raw: Any) -> [String: Any]? {
            guard let el = raw as? NSAccessibilityElement else { return nil }
            axTotalNodeCount += 1
            let roleRaw = el.accessibilityRole()?.rawValue ?? "AXUnknown"
            axRoleSet.insert(roleRaw)
            let subRaw: [Any] = el.accessibilityChildren() ?? []
            let subSerialized = subRaw.compactMap { serializeAX($0) }
            let nodeID: String
            if let leaf = el as? ZeroKitAXElement {
                nodeID = leaf.regionID
            } else if let container = el as? ZeroKitAXContainerElement {
                nodeID = container.id
            } else {
                nodeID = el.accessibilityIdentifier() ?? ""
            }
            var node: [String: Any] = [
                "id": nodeID,
                "role": roleRaw,
                "label": el.accessibilityLabel() ?? "",
                "enabled": el.isAccessibilityEnabled(),
                "childCount": subSerialized.count
            ]
            let resolvedAXRegion = (el as? ZeroKitAXElement).flatMap { axBridge.currentRegion(for: $0.regionID) }
                ?? (!nodeID.isEmpty ? axBridge.currentRegion(for: nodeID) : nil)
            let isRedacted = (resolvedAXRegion.map(isSensitive) ?? false)
                || (!nodeID.isEmpty && isRegionIDSecure(nodeID, in: snap.scene))
            if let val = el.accessibilityValue() as? String, !val.isEmpty {
                node["value"] = maskedSecureValue(val, isSecure: isRedacted)
            } else if !isRedacted, let num = el.accessibilityValue() as? NSNumber {
                node["value"] = num
            }
            if !subSerialized.isEmpty {
                node["children"] = subSerialized
            }
            return node
        }
        let axTreeDTO = axChildren.compactMap { serializeAX($0) }

        let hitRegionsDTO: [[String: Any]] = snap.scene.hitRegions.map { r in
            let redacted = isSensitive(r)
            let safeValue = maskedSecureValue(r.value ?? "", isSecure: redacted)
            var dict: [String: Any] = [
                "id": r.id,
                "actionID": r.actionID,
                "role": r.role.rawValue,
                "axRole": ZeroKitAXElement.exportedRoleName(for: r.role),
                "label": r.label,
                "value": safeValue,
                "rect": [
                    "x": (Double(r.rectPt.origin.x) * 10).rounded() / 10,
                    "y": (Double(r.rectPt.origin.y) * 10).rounded() / 10,
                    "w": (Double(r.rectPt.width) * 10).rounded() / 10,
                    "h": (Double(r.rectPt.height) * 10).rounded() / 10
                ],
                "zOrder": r.zOrder,
                "isSelected": r.isSelected,
                "isEnabled": r.isEnabled,
                "isInteractive": r.isInteractive,
                "isInvalid": r.isInvalid
            ]
            if r.isSecure { dict["isSecure"] = true }
            if r.redactInInspector { dict["redactInInspector"] = true }
            if let fg = r.focusGroupID { dict["focusGroupID"] = fg }
            if !redacted, let nv = r.numericValue { dict["numericValue"] = nv }
            if !redacted, let nr = r.numericRange { dict["numericRange"] = [nr.lowerBound, nr.upperBound] }
            if let exp = r.isExpanded { dict["isExpanded"] = exp }
            return dict
        }

        let sceneAudit = snap.scene.auditInvariants(activeModalMinZOrder: canvas.activeModalMinZOrder)
        var checks: [[String: Any]] = []
        let fbCheck = verifyNonBlankFramebuffer(snap.image)
        checks.append(["name": "non_empty_framebuffer", "passed": fbCheck.passed, "lumaRange": fbCheck.lumaRange])
        let hasAX = !axChildren.isEmpty
        checks.append(["name": "non_empty_ax_projection", "passed": hasAX, "topLevelCount": axChildren.count, "totalNodes": axTotalNodeCount])
        let noGhostFailures = failedDiagnoses.isEmpty && sceneAudit.ghostClickDiagnostics.isEmpty
        checks.append(["name": "zero_ghost_click_occlusions", "passed": noGhostFailures, "failures": failedDiagnoses.count + sceneAudit.ghostClickDiagnostics.count])
        let designErrors = sceneAudit.designViolations.filter { $0.severity == .error }
        checks.append([
            "name": "design_polarity_and_vibrancy",
            "passed": designErrors.isEmpty,
            "violations": designErrors.map { "[\($0.rule)] \($0.message)" }
        ])
        let allActionsOK = failedActions.isEmpty
        checks.append(["name": "all_actions_succeeded", "passed": allActionsOK, "failures": failedActions.count])
        #if DEBUG
        let cpuBudgetMs: Double = ProcessInfo.processInfo.environment["CI"] != nil ? 25.0 : 8.33
        #else
        let cpuBudgetMs: Double = 8.33
        #endif
        let gpuWithinBudget = snap.metrics.cpuEncodeMs < cpuBudgetMs
        checks.append(["name": "cpu_encode_under_120hz_budget", "passed": gpuWithinBudget, "cpuEncodeMs": snap.metrics.cpuEncodeMs, "budgetMs": cpuBudgetMs])

        var extraFields: [String: Any] = [:]
        if let extraReport {
            let extra = extraReport(canvas, controller, snap, actionLog)
            extraFields = extra.fields
            checks.append(contentsOf: extra.checks)
        }

        let allPassed = checks.allSatisfy { ($0["passed"] as? Bool) == true }
        var axProjectionDict: [String: Any] = [
            "topLevelCount": axChildren.count,
            "totalNodeCount": axTotalNodeCount,
            "exportedRoles": axRoleSet.sorted()
        ]
        if viewMode == .full {
            axProjectionDict["tree"] = axTreeDTO
        }
        var out: [String: Any] = [
            "view": viewMode.rawValue,
            "viewportPt": ["w": Double(canvas.bounds.width), "h": Double(canvas.bounds.height)],
            "pixelSize": ["w": snap.image.width, "h": snap.image.height],
            "scale": Double(captureScale),
            "isLightMode": canvas.isLightMode,
            "metrics": [
                "cpuEncodeMs": snap.metrics.cpuEncodeMs,
                "gpuExecMs": snap.metrics.gpuExecMs,
                "drawCalls": snap.metrics.drawCalls,
                "uiInstances": snap.metrics.uiInstances,
                "glyphQuads": snap.metrics.glyphQuads
            ],
            "axProjection": axProjectionDict,
            "hitRegionCount": hitRegionsDTO.count,
            "actionLog": actionLog,
            "invariants": [
                "allPassed": allPassed,
                "checks": checks
            ]
        ]
        switch viewMode {
        case .full:
            out["hitRegions"] = hitRegionsDTO
        case .navigation:
            out["elementFormat"] = "id|role|label|value|flags"
            out["elements"] = snap.scene.hitRegions
                .filter { $0.isInteractive && isRegionVisibleForProjection($0, in: snap.scene) }
                .map { compactElementRow(for: $0) }
        case .reading:
            out["elementFormat"] = "id|role|label|value|flags"
            out["elements"] = snap.scene.hitRegions
                .filter {
                    isRegionVisibleForProjection($0, in: snap.scene)
                        && ($0.isInteractive || !$0.label.isEmpty || !($0.value ?? "").isEmpty)
                }
                .map { compactElementRow(for: $0) }
        }
        for (k, v) in extraFields {
            out[k] = v
        }
        if let screenshotPath {
            out["screenshotPath"] = screenshotPath
        }

        let jsonOptions: JSONSerialization.WritingOptions = (viewMode == .full) ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        let jsonData = try JSONSerialization.data(withJSONObject: out, options: jsonOptions)
        return InspectResult(
            report: out,
            jsonData: jsonData,
            allInvariantsPassed: allPassed,
            finalSnapshot: snap
        )
    }

    /// Drop-in CLI hook for any ZeroKit macOS app's `main.swift`.
    /// When `--agent-inspect` is present, runs headless inspection, prints JSON to stdout, and exits
    /// (`0` on success, `1` on error or failed `--assert-invariants`). Returns `false` when `--agent-inspect` is absent.
    @discardableResult
    public static func runIfRequested(
        arguments: [String] = CommandLine.arguments,
        defaultSize: CGSize = CGSize(width: 1120, height: 740),
        defaultScale: Float = 2.0,
        makeCanvas: ((NSRect, MTLDevice) throws -> ZeroKitCanvasView)? = nil,
        makeController: () throws -> ZeroKitPageController,
        configure: ((ZeroKitCanvasView, ZeroKitPageController, [String]) throws -> Void)? = nil,
        customAction: ((String, [String: Any], inout ActionContext) throws -> [String: Any]?)? = nil,
        extraReport: ((ZeroKitCanvasView, ZeroKitPageController, HeadlessSnapshot, [[String: Any]]) -> (fields: [String: Any], checks: [[String: Any]]))? = nil
    ) -> Bool {
        guard shouldRun(arguments: arguments) else { return false }
        let assertInvariants = arguments.contains("--assert-invariants")
        do {
            let result = try inspect(
                arguments: arguments,
                defaultSize: defaultSize,
                defaultScale: defaultScale,
                makeCanvas: makeCanvas,
                makeController: makeController,
                configure: configure,
                customAction: customAction,
                extraReport: extraReport
            )
            print(String(data: result.jsonData, encoding: .utf8) ?? "{}")
            if assertInvariants && !result.allInvariantsPassed {
                fputs("Agent inspect invariant assertion failed.\n", stderr)
                exit(1)
            }
            exit(0)
        } catch {
            fputs("ZeroKitAgentInspect failed: \(error)\n", stderr)
            exit(1)
        }
    }

    /// Runs headless inspection across one or more named scenes (`--scene <name|all>`, `--hover <id|x,y>`,
    /// `--screenshot-dir <dir>` or `--screenshot <path>`) without terminating the host process.
    public static func inspectScenes(
        _ scenes: [SceneSpec],
        arguments: [String] = CommandLine.arguments,
        device: MTLDevice? = nil
    ) throws -> MultiSceneInspectResult {
        guard !scenes.isEmpty else {
            throw InspectError.custom("ZeroKitAgentInspect.inspectScenes requires at least one SceneSpec.")
        }
        let requested = argumentValue("--scene", in: arguments)
        let selected: [SceneSpec]
        if let req = requested {
            if req.lowercased() == "all" {
                selected = scenes
            } else if let match = scenes.first(where: { $0.name.lowercased() == req.lowercased() }) {
                selected = [match]
            } else {
                let names = scenes.map(\.name).joined(separator: ", ")
                throw InspectError.custom("Unknown --scene '\(req)'. Available scenes: \(names), all")
            }
        } else {
            selected = [scenes[0]]
        }

        let screenshotDir = argumentValue("--screenshot-dir", in: arguments)
        let baseScreenshot = argumentValue("--screenshot", in: arguments)
        let resolvedDevice = device ?? MTLCreateSystemDefaultDevice()
        guard let resolvedDevice else {
            throw InspectError.metalUnavailable
        }

        func stripFlag(_ flag: String, from args: [String]) -> [String] {
            var out: [String] = []
            var i = 0
            while i < args.count {
                if args[i] == flag {
                    i += 2
                } else {
                    out.append(args[i])
                    i += 1
                }
            }
            return out
        }

        let cleanedArgs = stripFlag("--screenshot", from: stripFlag("--screenshot-dir", from: stripFlag("--scene", from: arguments)))
        var sceneResults: [String: InspectResult] = [:]
        var sceneReports: [String: Any] = [:]
        var passedCount = 0

        func sanitizedSceneSlug(_ raw: String) throws -> String {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            let cleaned = String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
            guard !cleaned.isEmpty, cleaned != ".", cleaned != ".." else {
                throw InspectError.custom("Invalid scene name '\(raw)' for screenshot output.")
            }
            return cleaned
        }

        for spec in selected {
            var sceneArgs = cleanedArgs
            if let dir = screenshotDir, !dir.isEmpty {
                let safeName = try sanitizedSceneSlug(spec.name)
                let baseDir = URL(fileURLWithPath: dir, isDirectory: true).standardizedFileURL
                let outURL = baseDir.appendingPathComponent("\(safeName).png").standardizedFileURL
                guard outURL.deletingLastPathComponent().path == baseDir.path else {
                    throw InspectError.custom("Scene screenshot path escapes --screenshot-dir for scene '\(spec.name)'.")
                }
                sceneArgs.append(contentsOf: ["--screenshot", outURL.path])
            } else if let base = baseScreenshot, !base.isEmpty {
                if selected.count == 1 {
                    sceneArgs.append(contentsOf: ["--screenshot", base])
                } else {
                    let safeName = try sanitizedSceneSlug(spec.name)
                    let url = URL(fileURLWithPath: base).standardizedFileURL
                    let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
                    let stem = url.deletingPathExtension().lastPathComponent
                    let outURL = url.deletingLastPathComponent().appendingPathComponent("\(stem)_\(safeName).\(ext)").standardizedFileURL
                    guard outURL.deletingLastPathComponent().path == url.deletingLastPathComponent().path else {
                        throw InspectError.custom("Scene screenshot path escapes target directory for scene '\(spec.name)'.")
                    }
                    sceneArgs.append(contentsOf: ["--screenshot", outURL.path])
                }
            }
            let result = try inspect(
                arguments: sceneArgs,
                defaultSize: spec.defaultSize,
                defaultScale: spec.defaultScale,
                device: resolvedDevice,
                makeCanvas: spec.makeCanvas,
                makeController: spec.makeController,
                configure: spec.configure,
                customAction: spec.customAction,
                extraReport: spec.extraReport
            )
            sceneResults[spec.name] = result
            sceneReports[spec.name] = result.report
            if result.allInvariantsPassed {
                passedCount += 1
            }
        }

        let allPassed = (passedCount == selected.count)
        let aggregate: [String: Any] = [
            "selectedScenes": selected.map(\.name),
            "availableScenes": scenes.map(\.name),
            "summary": [
                "total": selected.count,
                "passed": passedCount,
                "failed": selected.count - passedCount,
                "allPassed": allPassed
            ],
            "scenes": sceneReports
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: aggregate, options: [.prettyPrinted, .sortedKeys])
        return MultiSceneInspectResult(
            sceneResults: sceneResults,
            report: aggregate,
            jsonData: jsonData,
            allInvariantsPassed: allPassed
        )
    }

    /// Multi-scene CLI hook for apps with multiple screens/pages (`--agent-inspect --scene <name|all>`).
    /// Supports `--hover <id|x,y>`, `--screenshot-dir <dir>`, and aggregate `--assert-invariants`.
    @discardableResult
    public static func runScenes(
        _ scenes: [SceneSpec],
        arguments: [String] = CommandLine.arguments
    ) -> Bool {
        guard shouldRun(arguments: arguments) else { return false }
        let assertInvariants = arguments.contains("--assert-invariants")
        do {
            let result = try inspectScenes(scenes, arguments: arguments)
            print(String(data: result.jsonData, encoding: .utf8) ?? "{}")
            if assertInvariants && !result.allInvariantsPassed {
                fputs("Agent inspect multi-scene invariant assertion failed.\n", stderr)
                exit(1)
            }
            exit(0)
        } catch {
            fputs("ZeroKitAgentInspect failed: \(error)\n", stderr)
            exit(1)
        }
    }

    /// Convenience dictionary overload for `runScenes(_:)` when all scenes share default canvas settings.
    @discardableResult
    public static func runScenes(
        _ scenes: [String: () throws -> ZeroKitPageController],
        defaultSize: CGSize = CGSize(width: 1120, height: 740),
        defaultScale: Float = 2.0,
        arguments: [String] = CommandLine.arguments
    ) -> Bool {
        let specs = scenes.keys.sorted().compactMap { name -> SceneSpec? in
            guard let factory = scenes[name] else { return nil }
            return SceneSpec(name: name, defaultSize: defaultSize, defaultScale: defaultScale, makeController: factory)
        }
        return runScenes(specs, arguments: arguments)
    }

    private static func mapKeyName(_ keyName: String) -> (UInt16, String)? {
        switch keyName {
        case "return", "enter": return (36, "\r")
        case "escape", "esc": return (53, "\u{1B}")
        case "tab": return (48, "\t")
        case "backspace", "delete": return (51, "\u{7F}")
        case "forwarddelete", "del": return (117, "")
        case "space": return (49, " ")
        case "up": return (126, "")
        case "down": return (125, "")
        case "left": return (123, "")
        case "right": return (124, "")
        case "home": return (115, "")
        case "end": return (119, "")
        case "pageup": return (116, "")
        case "pagedown": return (121, "")
        default: return ansiKeyCodes[keyName].map { ($0, keyName) }
        }
    }

    /// US-ANSI virtual key codes, so every letter and digit reaches shortcuts and typeahead.
    private static let ansiKeyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29
    ]
}
#endif
