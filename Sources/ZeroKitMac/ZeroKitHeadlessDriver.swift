#if os(macOS)
import AppKit
import CoreGraphics
import Darwin
import Foundation
import Metal
import ZeroKitCore

/// Per-frame state produced by `ZeroKitHeadlessDriver` alongside the rendered `MTLTexture`.
public struct ZeroKitHeadlessFrameState: Sendable {
    public let frameIndex: Int
    public let simTime: Double
    public let widthPx: Int
    public let heightPx: Int
    public let scale: Float
    public let cursorX: Double?
    public let cursorY: Double?
    public let cursorKind: String
    public let hoveredID: String?
    public let gpuExecMs: Double
    public let events: [[String: String]]
}

/// Pure-Metal headless UI driver for any macOS ZeroKit application.
///
/// Renders ZeroKit views directly into an `MTLTexture` (or zero-copy Apple Silicon UMA shared-memory
/// `MTLBuffer`) on a deterministic simulated clock (`simTime`), with zero `CGImage` readback, zero
/// video/PNG encoding, and zero on-screen window or cursor hijacking.
///
/// Supports both:
/// - **In-process Swift API:** call `stepAndRender(...)` directly and consume the returned `MTLTexture`.
/// - **Cross-process NDJSON + UMA Shared Memory Server (`--headless-driver`):** external render pipelines
///   drive the real compiled app over stdin/stdout JSON lines while sharing GPU textures in unified memory.
@MainActor
public final class ZeroKitHeadlessDriver {
    public let canvas: ZeroKitCanvasView
    public var scale: Float
    public private(set) var simTime: CFTimeInterval = 0
    public private(set) var frameIndex: Int = 0
    public private(set) var pointerPt: CGPoint?
    public private(set) var hoveredID: String?
    public private(set) var lastScene: RenderScene?

    private var queuedEvents: [[String: String]] = []

    /// Active server-mode driver instance (allows app hooks to call `ZeroKitHeadlessDriver.emitCurrentEvent`).
    public private(set) static weak var current: ZeroKitHeadlessDriver?

    /// Returns `true` when `--headless-driver` is present in `arguments`.
    public static func shouldRun(arguments: [String] = CommandLine.arguments) -> Bool {
        arguments.contains("--headless-driver")
    }

    /// Emits a custom app event into the active headless driver's next frame payload (no-op if not driving).
    public static func emitCurrentEvent(_ name: String, payload: [String: String] = [:]) {
        current?.emitEvent(name, payload: payload)
    }

    public init(
        canvas: ZeroKitCanvasView,
        sizePt: CGSize = CGSize(width: 1180, height: 760),
        scale: Float = 2.0,
        isLightMode: Bool? = nil
    ) {
        self.canvas = canvas
        self.scale = max(1.0, min(4.0, scale))
        self.canvas.frame = NSRect(origin: .zero, size: sizePt)
        if let light = isLightMode {
            self.canvas.isLightMode = light
        }
    }

    public func emitEvent(_ name: String, payload: [String: String] = [:]) {
        var entry = payload
        entry["event"] = name
        entry["simTime"] = String(format: "%.6f", simTime)
        queuedEvents.append(entry)
    }

    public func resize(to sizePt: CGSize, scale: Float? = nil) {
        let clampedW = max(320, min(4096, sizePt.width))
        let clampedH = max(240, min(4096, sizePt.height))
        canvas.frame = NSRect(origin: .zero, size: CGSize(width: clampedW, height: clampedH))
        if let s = scale {
            self.scale = max(1.0, min(4.0, s))
        }
    }

    /// Moves the synthetic pointer and updates hover hit-testing on the real `ZeroKitPageController`.
    @discardableResult
    public func setPointer(_ pointPt: CGPoint?) -> String? {
        pointerPt = pointPt
        if let pt = pointPt {
            let hit = lastScene?.hitTest(pointPt: pt, minZOrder: canvas.activeModalMinZOrder)
            hoveredID = hit?.actionID
            canvas.setSyntheticPointer(pt, hoveredID: hoveredID)
            canvas.controller?.handleHover(id: hoveredID, pointerPt: pt)
        } else {
            hoveredID = nil
            canvas.setSyntheticPointer(nil, hoveredID: nil)
            canvas.controller?.handleHover(id: nil, pointerPt: nil)
        }
        return hoveredID
    }

    /// Resolves a semantic hit region center point by exact or substring `actionID` / `id`.
    public func resolveRegionCenter(id: String) -> (region: HitRegion, point: CGPoint)? {
        guard let scene = lastScene else { return nil }
        let minZ = canvas.activeModalMinZOrder
        let eligible = minZ.map { mz in scene.hitRegions.filter { $0.zOrder >= mz } } ?? scene.hitRegions
        switch RenderScene.resolveTarget(in: eligible, id: id) {
        case .resolved(let r, _):
            let rect = r.clipRectPt.map { r.screenBoundingRectPt.intersection($0) } ?? r.screenBoundingRectPt
            return (r, CGPoint(x: rect.midX, y: rect.midY))
        default:
            if let match = eligible.first(where: { $0.actionID == id || $0.id == id || $0.actionID.contains(id) }) {
                let rect = match.clipRectPt.map { match.screenBoundingRectPt.intersection($0) } ?? match.screenBoundingRectPt
                return (match, CGPoint(x: rect.midX, y: rect.midY))
            }
            return nil
        }
    }

    /// Performs a real pointer click (pointerDown → pointerUp → handleAction) at `pointPt`.
    @discardableResult
    public func click(at pointPt: CGPoint, clickCount: Int = 1, modifiers: KeyModifiers = []) -> String? {
        guard let ctrl = canvas.controller else { return nil }
        _ = setPointer(pointPt)
        let minZ = canvas.activeModalMinZOrder
        let hit = lastScene?.hitTest(pointPt: pointPt, minZOrder: minZ)
        canvas.setKeyboardFocus(to: nil)
        let consumed = ctrl.handlePointerDown(pointPt: pointPt, clickCount: clickCount, modifiers: modifiers)
        ctrl.handlePointerUp(pointPt: pointPt)
        if consumed {
            if let activeTextID = ctrl.activeTextInputContext?.id {
                canvas.focusedElementID = activeTextID
            }
            return hit?.actionID ?? "consumed"
        } else if let hit {
            canvas.focusedElementID = hit.id
            ctrl.handleAction(id: hit.actionID, pointPt: pointPt, modifiers: modifiers, clickCount: clickCount)
            return hit.actionID
        }
        return nil
    }

    /// Dispatches a real vertical or horizontal scroll delta with AppKit phase/momentum semantics.
    public func scroll(
        dx: Float = 0,
        dy: Float = 0,
        phase: NSEvent.Phase = .changed,
        momentumPhase: NSEvent.Phase = [],
        isPrecise: Bool = true,
        zoneID: String = ""
    ) {
        guard let ctrl = canvas.controller else { return }
        ScrollAxisState.activeEventTimestamp = simTime
        defer { ScrollAxisState.activeEventTimestamp = nil }
        if abs(dx) > 1e-4 {
            ctrl.handleHorizontalScroll(
                zoneID: zoneID,
                deltaX: dx,
                phase: phase,
                momentumPhase: momentumPhase,
                isPrecise: isPrecise,
                viewportPt: canvas.bounds.size
            )
        }
        if abs(dy) > 1e-4 || abs(dx) <= 1e-4 {
            ctrl.handleVerticalScroll(
                deltaY: dy,
                phase: phase,
                momentumPhase: momentumPhase,
                isPrecise: isPrecise,
                viewportPt: canvas.bounds.size
            )
        }
    }

    /// Dispatches a keyboard event into the active `ZeroKitPageController`.
    @discardableResult
    public func keyDown(key: String, modifiers: KeyModifiers = []) -> Bool {
        guard let ctrl = canvas.controller else { return false }
        let keyCode: UInt16
        let chars: String
        switch key.lowercased() {
        case "escape", "esc": keyCode = 53; chars = "\u{1B}"
        case "return", "enter": keyCode = 36; chars = "\r"
        case "tab": keyCode = 48; chars = "\t"
        case "space", " ": keyCode = 49; chars = " "
        case "backspace", "delete": keyCode = 51; chars = "\u{7F}"
        case "left": keyCode = 123; chars = ""
        case "right": keyCode = 124; chars = ""
        case "down": keyCode = 125; chars = ""
        case "up": keyCode = 126; chars = ""
        default: keyCode = 0; chars = key
        }
        return ctrl.handleKeyDown(KeyEvent(
            keyCode: keyCode,
            characters: chars,
            charactersIgnoringModifiers: chars,
            modifiers: modifiers
        ))
    }

    /// Advances `simTime`, steps controller + host springs, and renders directly into an `MTLTexture`
    /// (and optionally blits directly into a caller-provided Apple Silicon UMA `MTLBuffer`).
    public func stepAndRender(
        dt: Float,
        externalBackdrop: MTLTexture? = nil,
        externalBackdropOffsetPx: SIMD2<Float> = .zero,
        externalBackdropScale: Float? = nil,
        destinationBuffer: MTLBuffer? = nil,
        destinationBytesPerRow: Int = 0,
        pixelFormat: MTLPixelFormat = .bgra8Unorm,
        waitUntilCompleted: Bool = true
    ) -> (texture: MTLTexture, state: ZeroKitHeadlessFrameState)? {
        if dt > 0 {
            simTime += Double(dt)
            _ = canvas.controller?.step(dt: dt, viewportPt: canvas.bounds.size, now: simTime)
            canvas.stepAnimationsForTesting(dt: dt)
        }
        // Keep hover synced if scroll/animation moved elements under the pointer.
        if let pt = pointerPt, let scene = lastScene {
            let hit = scene.hitTest(pointPt: pt, minZOrder: canvas.activeModalMinZOrder)
            if hit?.actionID != hoveredID {
                hoveredID = hit?.actionID
                canvas.setSyntheticPointer(pt, hoveredID: hoveredID)
                canvas.controller?.handleHover(id: hoveredID, pointerPt: pt)
            }
        }
        guard let rendered = canvas.renderHeadlessFrame(
            scaleOverride: scale,
            timeOverride: Float(simTime),
            pixelFormat: pixelFormat,
            externalBackdrop: externalBackdrop,
            externalBackdropOffsetPx: externalBackdropOffsetPx,
            externalBackdropScale: externalBackdropScale,
            destinationBuffer: destinationBuffer,
            destinationBytesPerRow: destinationBytesPerRow,
            waitUntilCompleted: waitUntilCompleted
        ) else {
            return nil
        }
        lastScene = rendered.scene
        let cursorKind = resolveCursorKind()
        let emitted = queuedEvents
        queuedEvents.removeAll(keepingCapacity: true)
        let state = ZeroKitHeadlessFrameState(
            frameIndex: frameIndex,
            simTime: simTime,
            widthPx: rendered.texture.width,
            heightPx: rendered.texture.height,
            scale: scale,
            cursorX: pointerPt.map { Double($0.x) },
            cursorY: pointerPt.map { Double($0.y) },
            cursorKind: cursorKind,
            hoveredID: hoveredID,
            gpuExecMs: rendered.gpuExecMs,
            events: emitted
        )
        frameIndex += 1
        return (rendered.texture, state)
    }

    /// Lists visible interactive regions in the most recently rendered scene.
    public func queryRegions() -> [[String: Any]] {
        guard let scene = lastScene else { return [] }
        let minZ = canvas.activeModalMinZOrder
        let eligible = minZ.map { mz in scene.hitRegions.filter { $0.zOrder >= mz } } ?? scene.hitRegions
        return eligible.compactMap { r -> [String: Any]? in
            let rect = r.clipRectPt.map { r.screenBoundingRectPt.intersection($0) } ?? r.screenBoundingRectPt
            guard !rect.isNull, rect.width > 1, rect.height > 1 else { return nil }
            return [
                "id": r.id,
                "actionID": r.actionID,
                "label": r.label,
                "role": "\(r.role)",
                "x": Double(rect.minX),
                "y": Double(rect.minY),
                "w": Double(rect.width),
                "h": Double(rect.height),
                "midX": Double(rect.midX),
                "midY": Double(rect.midY),
                "zOrder": r.zOrder
            ]
        }
    }

    private func resolveCursorKind() -> String {
        guard let pt = pointerPt, let ctrl = canvas.controller else { return "arrow" }
        if let cursor = ctrl.preferredCursor(for: hoveredID, pointPt: pt) {
            if cursor === NSCursor.pointingHand { return "pointingHand" }
            if cursor === NSCursor.iBeam { return "ibeam" }
            if cursor === NSCursor.openHand { return "openHand" }
            if cursor === NSCursor.closedHand { return "closedHand" }
            return "arrow"
        }
        // Fallback: interactive hit regions in ZeroKit cards/buttons show pointingHand when hovered.
        if let hid = hoveredID, !hid.isEmpty {
            return "pointingHand"
        }
        return "arrow"
    }

    // MARK: - Apple Silicon UMA Shared-Memory Mapping

    private final class MappedUMABuffer {
        let fd: Int32
        let ptr: UnsafeMutableRawPointer
        let mappedSize: Int
        let buffer: MTLBuffer
        let bytesPerRow: Int
        let widthPx: Int
        let heightPx: Int
        let texture: MTLTexture?

        init?(device: MTLDevice, path: String, widthPx: Int, heightPx: Int, bytesPerRow: Int, createTexture: Bool) {
            let pageSize = Int(getpagesize())
            let rawBytes = bytesPerRow * heightPx
            let alignedSize = ((rawBytes + pageSize - 1) / pageSize) * pageSize
            let fd = open(path, O_RDWR)
            guard fd >= 0 else { return nil }
            var st = stat()
            guard fstat(fd, &st) == 0, Int(st.st_size) >= alignedSize else {
                close(fd)
                return nil
            }
            guard let ptr = mmap(nil, alignedSize, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0),
                  ptr != MAP_FAILED else {
                close(fd)
                return nil
            }
            guard let buf = device.makeBuffer(
                bytesNoCopy: ptr,
                length: alignedSize,
                options: .storageModeShared,
                deallocator: nil
            ) else {
                munmap(ptr, alignedSize)
                close(fd)
                return nil
            }
            var tex: MTLTexture? = nil
            if createTexture {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .bgra8Unorm,
                    width: widthPx,
                    height: heightPx,
                    mipmapped: false
                )
                desc.usage = [.shaderRead]
                desc.storageMode = .shared
                tex = buf.makeTexture(descriptor: desc, offset: 0, bytesPerRow: bytesPerRow)
            }
            self.fd = fd
            self.ptr = ptr
            self.mappedSize = alignedSize
            self.buffer = buf
            self.bytesPerRow = bytesPerRow
            self.widthPx = widthPx
            self.heightPx = heightPx
            self.texture = tex
        }

        deinit {
            munmap(ptr, mappedSize)
            close(fd)
        }
    }

    // MARK: - Cross-Process NDJSON Server (`--headless-driver`)

    /// Runs a deterministic stdin/stdout NDJSON headless driver loop around a real `ZeroKitCanvasView`.
    ///
    /// Protocol commands (one JSON object per line on `stdin`):
    /// - `{"op":"init","widthPt":1180,"heightPt":760,"scale":2,"light":false,"shmPath":"...","bytesPerRow":9472}`
    ///   (optional `"backdropShmPath"`, `"backdropWidthPx"`, `"backdropHeightPx"`, `"backdropBytesPerRow"` for live behind-window glass)
    /// - `{"op":"waitMainRunLoop","seconds":0.5}`
    /// - `{"op":"step","dt":0.0416667,"backdropOffsetX":0,"backdropOffsetY":0}`
    /// - `{"op":"pointer","x":400,"y":300}` / `{"op":"pointer","id":"..."}` / `{"op":"pointer","clear":true}`
    /// - `{"op":"click","x":400,"y":300,"count":1}` / `{"op":"click","id":"..."}`
    /// - `{"op":"scroll","dx":0,"dy":-24,"phase":"changed","momentum":"none","precise":true}`
    /// - `{"op":"key","key":"escape","modifiers":[]}`
    /// - `{"op":"queryRegions"}`
    /// - `{"op":"custom","name":"...","payload":{...}}`
    /// - `{"op":"quit"}`
    public static func runServer(
        makeCanvas: @escaping @MainActor (CGSize, MTLDevice) throws -> ZeroKitCanvasView,
        customAction: (@MainActor (String, [String: Any], ZeroKitHeadlessDriver) -> [String: Any])? = nil
    ) -> Never {
        // Redirect accidental stdout prints from app frameworks to stderr? Keep a dedicated dup of stdout for protocol replies!
        let protoFD = dup(STDOUT_FILENO)
        dup2(STDERR_FILENO, STDOUT_FILENO)

        func sendReply(_ dict: [String: Any]) {
            guard let data = try? JSONSerialization.data(withJSONObject: dict, options: []) else { return }
            var line = data
            line.append(0x0A)
            line.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var written = 0
                while written < raw.count {
                    let n = write(protoFD, base.advanced(by: written), raw.count - written)
                    if n <= 0 { break }
                    written += n
                }
            }
        }

        guard let device = MTLCreateSystemDefaultDevice() else {
            sendReply(["ok": false, "error": "No Metal GPU device available"])
            exit(1)
        }

        var driver: ZeroKitHeadlessDriver?
        var frameSHM: MappedUMABuffer?
        var backdropSHM: MappedUMABuffer?

        func parsePhase(_ str: String?) -> NSEvent.Phase {
            switch str?.lowercased() {
            case "maybegin": return .mayBegin
            case "began": return .began
            case "changed": return .changed
            case "stationary": return .stationary
            case "ended": return .ended
            case "cancelled": return .cancelled
            default: return []
            }
        }

        func parseModifiers(_ list: [String]?) -> KeyModifiers {
            var mods: KeyModifiers = []
            for m in list ?? [] {
                switch m.lowercased() {
                case "command", "cmd": mods.insert(.command)
                case "shift": mods.insert(.shift)
                case "option", "alt": mods.insert(.option)
                case "control", "ctrl": mods.insert(.control)
                default: break
                }
            }
            return mods
        }

        // Read lines from stdin using FileHandle.standardInput asynchronously on a background reader thread
        // while executing all commands deterministically on @MainActor.
        let stdinFile = fdopen(STDIN_FILENO, "r")
        guard stdinFile != nil else {
            sendReply(["ok": false, "error": "Failed to open stdin"])
            exit(1)
        }

        sendReply(["ok": true, "ready": true, "protocol": "zerokit-headless-driver-v1"])

        var lineBuf: UnsafeMutablePointer<CChar>? = nil
        var lineCap: Int = 0
        while true {
            let len = getline(&lineBuf, &lineCap, stdinFile)
            if len <= 0 { break }
            let rawStr = String(cString: lineBuf!).trimmingCharacters(in: .whitespacesAndNewlines)
            if rawStr.isEmpty { continue }
            guard let jsonData = rawStr.data(using: .utf8),
                  let cmd = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
                  let op = cmd["op"] as? String else {
                sendReply(["ok": false, "error": "Invalid JSON command"])
                continue
            }

            switch op {
            case "init":
                let wPt = (cmd["widthPt"] as? NSNumber)?.doubleValue ?? 1180
                let hPt = (cmd["heightPt"] as? NSNumber)?.doubleValue ?? 760
                let scale = Float((cmd["scale"] as? NSNumber)?.doubleValue ?? 2.0)
                let light = cmd["light"] as? Bool
                let sizePt = CGSize(width: wPt, height: hPt)
                let pxW = max(4, Int((Float(wPt) * scale).rounded()))
                let pxH = max(4, Int((Float(hPt) * scale).rounded()))
                do {
                    let canvas = try makeCanvas(sizePt, device)
                    let drv = ZeroKitHeadlessDriver(canvas: canvas, sizePt: sizePt, scale: scale, isLightMode: light)
                    driver = drv
                    ZeroKitHeadlessDriver.current = drv
                    frameSHM = nil
                    backdropSHM = nil
                    if let shmPath = cmd["shmPath"] as? String,
                       let bpr = (cmd["bytesPerRow"] as? NSNumber)?.intValue, bpr > 0 {
                        frameSHM = MappedUMABuffer(
                            device: device,
                            path: shmPath,
                            widthPx: pxW,
                            heightPx: pxH,
                            bytesPerRow: bpr,
                            createTexture: false
                        )
                        if frameSHM == nil {
                            sendReply(["ok": false, "error": "Failed to map frame UMA shm at \(shmPath)"])
                            continue
                        }
                    }
                    if let bgPath = cmd["backdropShmPath"] as? String,
                       let bgW = (cmd["backdropWidthPx"] as? NSNumber)?.intValue,
                       let bgH = (cmd["backdropHeightPx"] as? NSNumber)?.intValue,
                       let bgBPR = (cmd["backdropBytesPerRow"] as? NSNumber)?.intValue,
                       bgW > 1, bgH > 1, bgBPR > 0 {
                        backdropSHM = MappedUMABuffer(
                            device: device,
                            path: bgPath,
                            widthPx: bgW,
                            heightPx: bgH,
                            bytesPerRow: bgBPR,
                            createTexture: true
                        )
                    }
                    // Warm up one frame so CoreText/Metal caches & initial hitRegions are populated.
                    _ = drv.stepAndRender(
                        dt: 0,
                        externalBackdrop: backdropSHM?.texture,
                        destinationBuffer: frameSHM?.buffer,
                        destinationBytesPerRow: frameSHM?.bytesPerRow ?? 0
                    )
                    sendReply([
                        "ok": true,
                        "widthPx": pxW,
                        "heightPx": pxH,
                        "scale": Double(scale),
                        "hasSHM": frameSHM != nil,
                        "hasBackdropSHM": backdropSHM?.texture != nil
                    ])
                } catch {
                    sendReply(["ok": false, "error": "Canvas init failed: \(error)"])
                }

            case "waitMainRunLoop":
                let seconds = max(0.0, min(30.0, (cmd["seconds"] as? NSNumber)?.doubleValue ?? 0.25))
                let deadline = Date().addingTimeInterval(seconds)
                while Date() < deadline {
                    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.015))
                }
                sendReply(["ok": true, "waited": seconds])

            case "step":
                guard let drv = driver else {
                    sendReply(["ok": false, "error": "Not initialized"])
                    continue
                }
                // Let any queued main-actor Combine/async UI updates settle before building the scene.
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.001))
                let dt = Float((cmd["dt"] as? NSNumber)?.doubleValue ?? (1.0 / 24.0))
                let bgOffX = Float((cmd["backdropOffsetX"] as? NSNumber)?.doubleValue ?? 0)
                let bgOffY = Float((cmd["backdropOffsetY"] as? NSNumber)?.doubleValue ?? 0)
                let bgScale = (cmd["backdropScale"] as? NSNumber).map { Float($0.doubleValue) }
                guard let (_, st) = drv.stepAndRender(
                    dt: dt,
                    externalBackdrop: backdropSHM?.texture,
                    externalBackdropOffsetPx: SIMD2<Float>(bgOffX, bgOffY),
                    externalBackdropScale: bgScale,
                    destinationBuffer: frameSHM?.buffer,
                    destinationBytesPerRow: frameSHM?.bytesPerRow ?? 0
                ) else {
                    sendReply(["ok": false, "error": "Render failed"])
                    continue
                }
                var cursorDict: [String: Any] = ["kind": st.cursorKind]
                if let cx = st.cursorX, let cy = st.cursorY {
                    cursorDict["x"] = cx
                    cursorDict["y"] = cy
                }
                sendReply([
                    "ok": true,
                    "frame": st.frameIndex,
                    "simTime": st.simTime,
                    "widthPx": st.widthPx,
                    "heightPx": st.heightPx,
                    "cursor": cursorDict,
                    "hoveredID": st.hoveredID ?? NSNull(),
                    "gpuExecMs": st.gpuExecMs,
                    "events": st.events
                ])

            case "pointer":
                guard let drv = driver else {
                    sendReply(["ok": false, "error": "Not initialized"])
                    continue
                }
                if (cmd["clear"] as? Bool) == true {
                    _ = drv.setPointer(nil)
                    sendReply(["ok": true, "hoveredID": NSNull()])
                } else if let x = (cmd["x"] as? NSNumber)?.doubleValue,
                          let y = (cmd["y"] as? NSNumber)?.doubleValue {
                    let hid = drv.setPointer(CGPoint(x: x, y: y))
                    sendReply(["ok": true, "x": x, "y": y, "hoveredID": hid ?? NSNull()])
                } else if let tid = cmd["id"] as? String,
                          let resolved = drv.resolveRegionCenter(id: tid) {
                    let hid = drv.setPointer(resolved.point)
                    sendReply([
                        "ok": true,
                        "x": Double(resolved.point.x),
                        "y": Double(resolved.point.y),
                        "hoveredID": hid ?? NSNull()
                    ])
                } else {
                    sendReply(["ok": false, "error": "Pointer target not found"])
                }

            case "click":
                guard let drv = driver else {
                    sendReply(["ok": false, "error": "Not initialized"])
                    continue
                }
                let count = (cmd["count"] as? NSNumber)?.intValue ?? 1
                let mods = parseModifiers(cmd["modifiers"] as? [String])
                var pt: CGPoint?
                if let x = (cmd["x"] as? NSNumber)?.doubleValue,
                   let y = (cmd["y"] as? NSNumber)?.doubleValue {
                    pt = CGPoint(x: x, y: y)
                } else if let tid = cmd["id"] as? String,
                          let resolved = drv.resolveRegionCenter(id: tid) {
                    pt = resolved.point
                }
                if let p = pt {
                    let target = drv.click(at: p, clickCount: count, modifiers: mods)
                    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
                    sendReply([
                        "ok": true,
                        "x": Double(p.x),
                        "y": Double(p.y),
                        "clickedID": target ?? NSNull()
                    ])
                } else {
                    sendReply(["ok": false, "error": "Click target not found"])
                }

            case "scroll":
                guard let drv = driver else {
                    sendReply(["ok": false, "error": "Not initialized"])
                    continue
                }
                let dx = Float((cmd["dx"] as? NSNumber)?.doubleValue ?? 0)
                let dy = Float((cmd["dy"] as? NSNumber)?.doubleValue ?? 0)
                let phase = parsePhase(cmd["phase"] as? String)
                let momentum = parsePhase(cmd["momentum"] as? String)
                let precise = (cmd["precise"] as? Bool) ?? true
                let zoneID = (cmd["zoneID"] as? String) ?? ""
                drv.scroll(dx: dx, dy: dy, phase: phase, momentumPhase: momentum, isPrecise: precise, zoneID: zoneID)
                sendReply(["ok": true])

            case "key":
                guard let drv = driver else {
                    sendReply(["ok": false, "error": "Not initialized"])
                    continue
                }
                let key = (cmd["key"] as? String) ?? ""
                let mods = parseModifiers(cmd["modifiers"] as? [String])
                let handled = drv.keyDown(key: key, modifiers: mods)
                sendReply(["ok": true, "handled": handled])

            case "queryRegions":
                guard let drv = driver else {
                    sendReply(["ok": false, "error": "Not initialized"])
                    continue
                }
                sendReply(["ok": true, "regions": drv.queryRegions()])

            case "custom":
                guard let drv = driver else {
                    sendReply(["ok": false, "error": "Not initialized"])
                    continue
                }
                let name = (cmd["name"] as? String) ?? ""
                let payload = (cmd["payload"] as? [String: Any]) ?? [:]
                if let customAction {
                    let res = customAction(name, payload, drv)
                    sendReply(res)
                } else {
                    sendReply(["ok": false, "error": "No customAction handler registered"])
                }

            case "quit":
                sendReply(["ok": true, "bye": true])
                free(lineBuf)
                exit(0)

            default:
                sendReply(["ok": false, "error": "Unknown op: \(op)"])
            }
        }
        free(lineBuf)
        exit(0)
    }
}
#endif
