import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI

/// Lab 12: Interactive 40-Year Apple UI Time Machine Desktop
///
/// Renders a complete, 100% interactive macOS desktop inside a single Metal view — Menu Bar with
/// live dropdown menus, era-authentic desktop wallpapers, draggable desktop icons, draggable &
/// focusable Finder window (working sidebar folders, icon/list views, traffic lights, file selection),
/// draggable System Settings window (live interactive 1:1 controls), and a 120 Hz magnifying Dock —
/// all seamlessly morphing across **1984 System 1 → 1997 Mac OS 8 → 2001 OS X Aqua → 2007 OS X Leopard
/// → 2014 OS X Yosemite → 2026 Liquid Glass** while keeping ZeroKit's outer window chrome crisp 2026 Glass.
@MainActor
public final class Lab12TimeMachineDesktop {

    // MARK: - Era Timeline State

    public var eraProgress: Float = AppleUIEra.maxProgress
    public var eraTour = AppleUIEraTour()
    public var isDraggingEraScrubber: Bool = false
    /// Easter egg: when enabled, the Time Machine's era leaks out of the desktop frame
    /// into the entire ZeroKit host app window (top nav bar, toolbar, scrubber, footer, and all tabs).
    public var temporalVortexEnabled: Bool = false
    var eraTrackRect: CGRect = .zero
    /// Frozen snapshot of `eraTrackRect` captured at pointer-down so dragging the slider can never
    /// create a layout-vs-pointer feedback oscillation across era transitions.
    var dragEraTrackRect: CGRect? = nil

    // MARK: - Desktop & Window State

    public enum SidebarFolder: Int, CaseIterable {
        case applications = 0
        case desktop = 1
        case documents = 2
        case downloads = 3

        var title: String {
            switch self {
            case .applications: return "Applications"
            case .desktop: return "Desktop"
            case .documents: return "Documents"
            case .downloads: return "Downloads"
            }
        }

        var symbol: String {
            switch self {
            case .applications: return "square.grid.2x2"
            case .desktop: return "menubar.dock.rectangle"
            case .documents: return "doc.text"
            case .downloads: return "arrow.down.circle"
            }
        }
    }

    public struct FinderFile {
        let id: String
        let name: String
        let kind: String
        let size: String
        let symbol: String
        let tint: SIMD4<Float>
    }

    public var desktopRect: CGRect = .zero
    public var finderVisible: Bool = true
    public var settingsVisible: Bool = true
    public var aboutVisible: Bool = false
    public var frontWindow: String = "finder" // "finder", "settings", or "about"
    var windowStack: [String] = ["settings", "finder"] // back-to-front ordering
    public var finderZoomed: Bool = false

    // Window origins relative to `desktopRect.origin`
    public var finderRelOrigin = CGPoint(x: 36, y: 48)
    public var settingsRelOrigin = CGPoint(x: 560, y: 82)
    public var aboutRelOrigin = CGPoint(x: 340, y: 124)
    public var finderCustomSize: CGSize? = nil
    public var settingsCustomSize: CGSize? = nil
    var lastFinderRect: CGRect = .zero
    var lastSettingsRect: CGRect = .zero
    var lastAboutRect: CGRect = .zero

    public struct ResizeEdges: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let left   = ResizeEdges(rawValue: 1 << 0)
        public static let right  = ResizeEdges(rawValue: 1 << 1)
        public static let top    = ResizeEdges(rawValue: 1 << 2)
        public static let bottom = ResizeEdges(rawValue: 1 << 3)
        public static let bottomRight: ResizeEdges = [.right, .bottom]
    }

    // Drag tracking
    enum DragMode {
        case none
        case eraScrubber
        case finderWindow(offset: CGPoint)
        case settingsWindow(offset: CGPoint)
        case aboutWindow(offset: CGPoint)
        case resizeWindow(win: String, edges: ResizeEdges, startPt: CGPoint, startRect: CGRect)
        case desktopIcon(index: Int, offset: CGPoint)
        case settingsSlider
    }
    var dragMode: DragMode = .none

    // Interactive Finder state
    public var selectedFolder: SidebarFolder = .applications
    public var selectedFileID: String = "f_zerokit"
    public var isListView: Bool = false

    // Interactive Desktop Icons (relative to right edge / top of desktop)
    public struct DesktopIcon {
        let id: String
        let title: String
        let symbol: String
        let tint: SIMD4<Float>
        var relPos: CGPoint // x = offset from right edge to icon center, y = offset from top of desktop
        var userMoved: Bool = false
    }
    public var desktopIcons: [DesktopIcon] = [
        DesktopIcon(id: "tm_desk_hd", title: "Macintosh HD", symbol: "internaldrive.fill", tint: SIMD4(0.68, 0.72, 0.78, 1), relPos: CGPoint(x: 56, y: 42)),
        DesktopIcon(id: "tm_desk_app", title: "ZeroKit.app", symbol: "bolt.fill", tint: SIMD4(0.16, 0.52, 0.98, 1), relPos: CGPoint(x: 56, y: 136)),
        DesktopIcon(id: "tm_desk_notes", title: "README.md", symbol: "doc.text.fill", tint: SIMD4(0.95, 0.96, 0.98, 1), relPos: CGPoint(x: 56, y: 230))
    ]
    public var selectedDesktopIconID: String? = nil

    // Interactive Menu Bar dropdown
    public var openMenuID: String? = nil // "apple" or "finder"

    // Interactive System Settings controls state
    public var settingsPrimaryClicks: Int = 0
    public var settingsSwitchOn: Bool = true
    public var settingsSwitchOff: Bool = false
    public var switchOnSpring = Spring1D(position: 1, target: 1, stiffness: 420, damping: 32)
    public var switchOffSpring = Spring1D(position: 0, target: 0, stiffness: 420, damping: 32)
    public var settingsChecked: Bool = true
    public var settingsUnchecked: Bool = false
    public var settingsRadio: Int = 1
    public var settingsSegment: Int = 1
    var settingsSliderBehavior = SliderBehavior(id: "tm_set_slider", value: 0.66)
    public var settingsSlider: Float {
        get { settingsSliderBehavior.value }
        set { settingsSliderBehavior.value = newValue }
    }
    public var settingsPopUpIdx: Int = 0
    public var settingsPopUpOpen: Bool = false
    var settingsSliderRect: CGRect = .zero
    var settingsSliderKnobWidthPt = SliderBehavior.defaultKnobWidthPt
    let popUpOptions = ["Metal 3", "Quartz", "QuickDraw"]

    // Dock magnification smooth cursor tracking (with dynamic icon center tracking!)
    var dockHoverX: Float? = nil
    var dockIconScales: [Float] = [1, 1, 1, 1, 1, 1, 1]
    var dockIconCentersX: [Float] = []
    var dockBarRect: CGRect = .zero

    // High-resolution era wallpapers (2001 Aqua, 2007 Leopard Aurora, 2014 Yosemite, 2026 Liquid Glass)
    var wallpaperAqua2001: MTLTexture?
    var wallpaperLeopard2007: MTLTexture?
    var wallpaperYosemite2014: MTLTexture?
    var wallpaperGlass2026: MTLTexture?
    var wallpapersUploaded: Bool = false

    var trackingControlID: String? = nil
    var isTrackingPointerInside: Bool = false
    var pressedControlID: String? { isTrackingPointerInside ? trackingControlID : nil }
    var settingsActionNote: String? = nil
    weak var iconDevice: MTLDevice? = nil

    public init() {}

    // MARK: - Window Focus & Classic About Dialog

    func focusWindow(_ win: String) {
        frontWindow = win
        windowStack.removeAll { $0 == win }
        windowStack.append(win)
    }

    public func openAboutZeroKit() {
        openMenuID = nil
        aboutVisible = true
        focusWindow("about")
    }

    func isWindowCoveredAt(_ pt: CGPoint, above target: String) -> Bool {
        guard let idx = windowStack.firstIndex(of: target) else { return false }
        for higher in windowStack.dropFirst(idx + 1) {
            if higher == "finder", finderVisible, lastFinderRect.contains(pt) { return true }
            if higher == "settings", settingsVisible, lastSettingsRect.contains(pt) { return true }
            if higher == "about", aboutVisible, lastAboutRect.contains(pt) { return true }
        }
        return false
    }

    /// Era-authentic window resize hit test (front-to-back):
    /// - Finder: bottom-right grow box in 1984–2007 (pre-Lion); all 4 edges & corners in 2014–2026 (post-Lion).
    /// - System Settings: fixed in 1984–2014 (Control Panel / System Preferences); vertical + bottom-right resizable in 2026.
    /// - About dialog: fixed in all eras.
    public func resizeTarget(at pt: CGPoint) -> (win: String, edges: ResizeEdges)? {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: .macOS)
        let modernAllEdge = (sw.w14 + sw.w26) >= 0.5
        let isSettingsResizable = sw.w26 >= 0.5
        let edgeBand: CGFloat = 8.0
        let cornerHit: CGFloat = 20.0

        for win in windowStack.reversed() {
            if win == "about", aboutVisible {
                if lastAboutRect.contains(pt) { return nil }
                continue
            }
            if win == "finder", finderVisible {
                let r = lastFinderRect
                guard r.width > 40, r.height > 40 else { continue }
                if modernAllEdge {
                    let outer = r.insetBy(dx: -edgeBand * 0.5, dy: -edgeBand * 0.5)
                    if outer.contains(pt) {
                        var e: ResizeEdges = []
                        if abs(pt.x - r.minX) <= edgeBand { e.insert(.left) }
                        if abs(pt.x - r.maxX) <= edgeBand { e.insert(.right) }
                        if abs(pt.y - r.minY) <= edgeBand { e.insert(.top) }
                        if abs(pt.y - r.maxY) <= edgeBand { e.insert(.bottom) }
                        if !e.isEmpty { return ("finder", e) }
                        if r.contains(pt) { return nil }
                    }
                } else {
                    // 1984–2007: iconic bottom-right grow box resize handle!
                    let growHit = CGRect(x: r.maxX - cornerHit, y: r.maxY - cornerHit, width: cornerHit + 4, height: cornerHit + 4)
                    if growHit.contains(pt) { return ("finder", .bottomRight) }
                    if r.contains(pt) { return nil }
                }
            }
            if win == "settings", settingsVisible {
                let r = lastSettingsRect
                guard r.width > 40, r.height > 40 else { continue }
                if isSettingsResizable {
                    let outer = r.insetBy(dx: -edgeBand * 0.5, dy: -edgeBand * 0.5)
                    if outer.contains(pt) {
                        var e: ResizeEdges = []
                        if abs(pt.y - r.minY) <= edgeBand { e.insert(.top) }
                        if abs(pt.y - r.maxY) <= edgeBand { e.insert(.bottom) }
                        if abs(pt.x - r.maxX) <= edgeBand && abs(pt.y - r.maxY) <= cornerHit { e.insert(.right); e.insert(.bottom) }
                        if !e.isEmpty { return ("settings", e) }
                        if r.contains(pt) { return nil }
                    }
                } else if r.contains(pt) {
                    return nil
                }
            }
        }
        return nil
    }

    // MARK: - Folder Contents

    func files(for folder: SidebarFolder) -> [FinderFile] {
        switch folder {
        case .applications:
            return [
                FinderFile(id: "f_zerokit", name: "ZeroKit.app", kind: "Application", size: "12.4 MB", symbol: "bolt.fill", tint: SIMD4(0.14, 0.52, 0.98, 1)),
                FinderFile(id: "f_settings", name: "System Settings", kind: "Application", size: "8.2 MB", symbol: "gearshape.fill", tint: SIMD4(0.56, 0.58, 0.62, 1)),
                FinderFile(id: "f_safari", name: "Safari", kind: "Application", size: "18.1 MB", symbol: "safari.fill", tint: SIMD4(0.10, 0.58, 0.96, 1)),
                FinderFile(id: "f_notes", name: "Notes", kind: "Application", size: "6.4 MB", symbol: "note.text", tint: SIMD4(0.95, 0.72, 0.14, 1)),
                FinderFile(id: "f_terminal", name: "Terminal", kind: "Utility", size: "4.1 MB", symbol: "terminal.fill", tint: SIMD4(0.16, 0.18, 0.22, 1)),
                FinderFile(id: "f_preview", name: "Preview", kind: "Application", size: "14.0 MB", symbol: "photo.fill", tint: SIMD4(0.22, 0.72, 0.88, 1))
            ]
        case .desktop:
            return [
                FinderFile(id: "f_hd", name: "Macintosh HD", kind: "Volume", size: "1 TB", symbol: "internaldrive.fill", tint: SIMD4(0.62, 0.66, 0.72, 1)),
                FinderFile(id: "f_readme", name: "README.md", kind: "Markdown", size: "14 KB", symbol: "doc.text.fill", tint: SIMD4(0.32, 0.62, 0.96, 1)),
                FinderFile(id: "f_photo", name: "Reinefjord.p3", kind: "Display P3", size: "4.8 MB", symbol: "photo.fill", tint: SIMD4(0.30, 0.54, 0.84, 1))
            ]
        case .documents:
            return [
                FinderFile(id: "f_arch", name: "LiquidGlass.metal", kind: "Metal Shader", size: "106 KB", symbol: "chevron.left.forwardslash.chevron.right", tint: SIMD4(0.76, 0.42, 0.96, 1)),
                FinderFile(id: "f_bench", name: "100MB-Bench.md", kind: "Markdown", size: "100 MB", symbol: "doc.richtext.fill", tint: SIMD4(0.24, 0.74, 0.46, 1)),
                FinderFile(id: "f_spec", name: "HIG-1984.pdf", kind: "Archive", size: "2.1 MB", symbol: "book.closed.fill", tint: SIMD4(0.92, 0.42, 0.24, 1))
            ]
        case .downloads:
            return [
                FinderFile(id: "f_dmg", name: "ZeroKit-1.0.dmg", kind: "Disk Image", size: "9.8 MB", symbol: "opticaldiscdrive.fill", tint: SIMD4(0.54, 0.58, 0.64, 1)),
                FinderFile(id: "f_sys1", name: "System1.1.img", kind: "Floppy 400K", size: "400 KB", symbol: "externaldrive.fill", tint: SIMD4(0.42, 0.46, 0.52, 1))
            ]
        }
    }

    // MARK: - Frame Step (120 Hz Springs & Auto-Tour)

    public func step(dt: Float, pointerPt: CGPoint?, device: MTLDevice?) -> Bool {
        var active = false
        if eraTour.step(dt: dt, eraProgress: &eraProgress) { active = true }
        if switchOnSpring.step(dt: dt) { active = true }
        if switchOffSpring.step(dt: dt) { active = true }

        // Keep 2001 Aqua pulsing button / animated Barber-Pole & 2007 Leopard twinkling stars alive!
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: .macOS)
        if sw.w01 > 0.20 || sw.w07 > 0.20 {
            active = true
        }

        // Smooth Dock parabolic hover magnification using actual live icon centers
        if let pt = pointerPt, dockBarRect.width > 20, dockBarRect.insetBy(dx: -28, dy: -32).contains(pt) {
            dockHoverX = Float(pt.x)
        } else {
            dockHoverX = nil
        }

        let dockCount = dockIconScales.count
        let uiScale = Float(min(1.0, max(0.72, min(desktopRect.width / 1000.0, desktopRect.height / 560.0))))
        let baseStep: Float = 42.0 * uiScale
        let totalW = Float(dockCount) * baseStep
        let fallbackStartX = Float(dockBarRect.midX) - totalW * 0.5 + baseStep * 0.5
        for i in 0..<dockCount {
            let cx = (i < dockIconCentersX.count) ? dockIconCentersX[i] : (fallbackStartX + Float(i) * baseStep)
            let targetScale: Float
            if let hx = dockHoverX, sw.w84 < 0.5 && sw.w97 < 0.5 {
                let dist = abs(hx - cx)
                let sigma: Float = 66.0 * uiScale
                let boost = expf(-(dist * dist) / (2.0 * sigma * sigma))
                targetScale = 1.0 + boost * 0.44
            } else {
                targetScale = 1.0
            }
            let diff = targetScale - dockIconScales[i]
            if abs(diff) > 0.004 {
                dockIconScales[i] += diff * min(1.0, dt * 18.0)
                active = true
            } else {
                dockIconScales[i] = targetScale
            }
        }

        ensureWallpapersLoaded(device: device)

        return active
    }

    private func ensureWallpapersLoaded(device: MTLDevice?) {
        if let dev = device { iconDevice = dev }
        guard !wallpapersUploaded, let dev = device ?? iconDevice else { return }
        wallpapersUploaded = true
        wallpaperAqua2001 = ShowcasePhotoLibrary.shared.resourceTexture(named: "era_2001_aqua.jpg", device: dev)
        wallpaperLeopard2007 = ShowcasePhotoLibrary.shared.resourceTexture(named: "era_2007_leopard.jpg", device: dev)
        wallpaperYosemite2014 = ShowcasePhotoLibrary.shared.resourceTexture(named: "era_2014_yosemite.jpg", device: dev)
        let assets = ShowcasePhotoLibrary.shared.assets
        let idx = assets.firstIndex(where: { $0.title.localizedCaseInsensitiveContains("Reinefjord") }) ?? 0
        wallpaperGlass2026 = ShowcasePhotoLibrary.shared.texture(at: idx, device: dev)
    }


    // MARK: - Scene Build

    public func buildScene(
        ctx: RenderContext,
        rect: CGRect,
        hoveredID: String?,
        pointerPt: CGPoint?,
        device: MTLDevice? = nil
    ) {
        ensureWallpapersLoaded(device: device)
        let pad: CGFloat = 14.0
        let syncSW = (temporalVortexEnabled && !ctx.lockModernChrome && ctx.eraProgress < AppleUIEra.identityThreshold)
            ? AppleUIEra.semanticWeights(for: ctx.eraProgress, timeline: .macOS)
            : (w84: Float(0), w97: Float(0), w01: Float(0), w07: Float(0), w12: Float(0), w14: Float(0), w26: Float(1))
        let flushT = CGFloat(min(1.0, syncSW.w07 + syncSW.w14))
        let barPadX = pad * (1.0 - flushT)
        let barY = rect.minY + 4.0 * (1.0 - flushT) - 8.0 * flushT
        let barH: CGFloat = 46.0 * (1.0 - flushT) + 42.0 * flushT
        let barRect = CGRect(x: rect.minX + barPadX, y: barY, width: max(360, rect.width - barPadX * 2), height: barH)

        // 1. TOP TIME MACHINE SCRUBBER BAR (locked crisp 2026 Glass unless Temporal Vortex leaks into app chrome!)
        if temporalVortexEnabled {
            buildTopEraScrubber(ctx: ctx, barRect: barRect, hoveredID: hoveredID)
        } else {
            ctx.withLockedModernChrome {
                buildTopEraScrubber(ctx: ctx, barRect: barRect, hoveredID: hoveredID)
            }
        }

        // 2. FULL INTERACTIVE macOS DESKTOP STAGE BELOW SCRUBBER
        let deskTop = barRect.maxY + 8.0
        let deskR = CGRect(
            x: rect.minX + pad,
            y: deskTop,
            width: max(400, rect.width - pad * 2),
            height: max(300, rect.maxY - deskTop - 8.0)
        )
        desktopRect = deskR

        // Clamp window positions & sizes cleanly if window resized (preserving user-resized custom sizes)
        let defaultFinderW: CGFloat = min(deskR.width - 40, finderZoomed ? min(660, deskR.width * 0.62) : min(500, deskR.width * 0.45))
        let defaultFinderH: CGFloat = min(deskR.height - 132, finderZoomed ? 430 : 356)
        let finderW: CGFloat = min(deskR.width - 28, max(300, finderZoomed ? defaultFinderW : (finderCustomSize?.width ?? defaultFinderW)))
        let finderH: CGFloat = min(deskR.height - 96, max(220, finderZoomed ? defaultFinderH : (finderCustomSize?.height ?? defaultFinderH)))

        let defaultSettingsW: CGFloat = min(deskR.width - 40, 412)
        let defaultSettingsH: CGFloat = min(deskR.height - 96, 388)
        let settingsW: CGFloat = min(deskR.width - 28, max(370, settingsCustomSize?.width ?? defaultSettingsW))
        let settingsH: CGFloat = min(deskR.height - 96, max(330, settingsCustomSize?.height ?? defaultSettingsH))

        finderRelOrigin.x = max(14, min(max(14, deskR.width - finderW - 14), finderRelOrigin.x))
        finderRelOrigin.y = max(32, min(max(32, deskR.height - finderH - 20), finderRelOrigin.y))
        if settingsRelOrigin.x > deskR.width - settingsW - 18 || settingsRelOrigin.x == 560 {
            settingsRelOrigin.x = max(24, min(deskR.width - settingsW - 118, finderRelOrigin.x + finderW + 18))
            if settingsRelOrigin.x + settingsW > deskR.width - 100 {
                settingsRelOrigin.x = max(24, deskR.width - settingsW - 112)
            }
        }
        settingsRelOrigin.y = max(32, min(max(32, deskR.height - settingsH - 20), settingsRelOrigin.y))

        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: .macOS)
        let desktopCornerR: Float = (sw.w84 > 0.5) ? 6.0 : 14.0

        // Clip outer frame shadow
        ctx.withLockedModernChrome {
            ctx.addSoftShadow(deskR, radiusPt: desktopCornerR, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, ctx.hostIsLightMode ? 0.16 : 0.42), layer: .baseChrome)
        }

        // 2A. ERA-MORPHING DESKTOP WALLPAPER (1984 1-bit stipple -> 1997 Platinum -> 2001 Aqua Silk -> 2007 Leopard Aurora -> 2014 Yosemite -> 2026 Reinefjord!)
        // Procedural retro patterns sit underneath for 1984 & 1997 (and as graceful fallback if any texture is missing).
        if (sw.w84 + sw.w97) > 0.005 || wallpaperAqua2001 == nil {
            ctx.addRect(
                deskR,
                radiusPt: desktopCornerR,
                fill: SIMD4(0.1, 0.2, 0.4, 1),
                clipPt: deskR,
                layer: .baseChrome,
                materialTag: 8.0,
                materialStrength: 1.0,
                bypassStyleTransform: true
            )
        }
        // Smooth constant-luminance photographic crossfade across 2001 -> 2007 -> 2014 -> 2026!
        let photoLayers: [(tex: MTLTexture?, weight: Float, prevWeight: Float)] = [
            (wallpaperAqua2001, sw.w01, sw.w84 + sw.w97),
            (wallpaperLeopard2007, sw.w07, sw.w01),
            (wallpaperYosemite2014, sw.w14, sw.w07),
            (wallpaperGlass2026, sw.w26, sw.w14)
        ]
        for (idx, item) in photoLayers.enumerated() {
            guard item.weight > 0.005, let tex = item.tex else { continue }
            // When transitioning from this photo to the next photo, keep this base photo at full 1.0 opacity
            // while the next photo dissolves cleanly over it (zero dark mid-transition dip!).
            let nextWeight = (idx + 1 < photoLayers.count) ? photoLayers[idx + 1].weight : 0
            let alpha: Float = (nextWeight > 0.005 && item.prevWeight < 0.005) ? 1.0 : min(1.0, item.weight)
            ctx.addCard(
                deskR,
                radiusPt: desktopCornerR,
                border: .zero,
                borderWidthPt: 0,
                tint: SIMD4(0.08, 0.12, 0.20, 1),
                shadowStrength: 0.0,
                rgbaTexture: tex,
                opacity: alpha,
                clipPt: deskR,
                layer: .baseChrome
            )
        }
        ctx.registerHit(HitRegion(id: "tm_desktop_bg", rectPt: deskR, clipRectPt: deskR, zOrder: 1, role: .group, label: "macOS Desktop"))

        // 2B. DESKTOP ICONS (Right edge — clickable & draggable!)
        buildDesktopIcons(ctx: ctx, deskR: deskR, sw: sw, hoveredID: hoveredID)

        // 2C. DRAGGABLE, FOCUSABLE INTERACTIVE WINDOWS (Finder, System Settings, and classic About ZeroKit dialog!)
        let uiScale = min(1.0, max(0.72, min(deskR.width / 1000.0, deskR.height / 560.0)))
        let dockClearance: CGFloat = 58.0 * uiScale + 22.0
        let finderRect = CGRect(x: deskR.minX + finderRelOrigin.x, y: deskR.minY + finderRelOrigin.y, width: finderW, height: min(finderH, max(220, deskR.height - dockClearance - 42)))
        let settingsRect = CGRect(x: deskR.minX + settingsRelOrigin.x, y: deskR.minY + settingsRelOrigin.y, width: settingsW, height: min(settingsH, max(240, deskR.height - dockClearance - 42)))

        let aboutW: CGFloat = min(deskR.width - 40, 336.0)
        let aboutH: CGFloat = 248.0
        aboutRelOrigin.x = max(14, min(max(14, deskR.width - aboutW - 14), aboutRelOrigin.x))
        aboutRelOrigin.y = max(34, min(max(34, deskR.height - aboutH - dockClearance), aboutRelOrigin.y))
        let aboutRect = CGRect(x: deskR.minX + aboutRelOrigin.x, y: deskR.minY + aboutRelOrigin.y, width: aboutW, height: aboutH)

        lastFinderRect = finderRect
        lastSettingsRect = settingsRect
        lastAboutRect = aboutRect

        let visibleWindows = windowStack.filter {
            ($0 == "finder" && finderVisible) || ($0 == "settings" && settingsVisible) || ($0 == "about" && aboutVisible)
        }
        // Place desktop windows on post-blur layers (.glassChrome -> .promotedCard -> .overlay) so EVERY window
        // (whether front or back!) always has the live blurred desktop wallpaper in `glassMipTex` for real macOS 27
        // NSGlassEffectView sidebar + CAChameleonLayer windowBackground tinting (never sampling fallbackTexture!).
        let layerLadder: [RenderLayer] = [.glassChrome, .promotedCard, .overlay]
        for (idx, win) in visibleWindows.enumerated() {
            let isFront = (idx == visibleWindows.count - 1)
            let zBase = 20 + idx * 25
            let slot = max(0, min(layerLadder.count - 1, idx))
            let winLayer = layerLadder[slot]
            if win == "finder" {
                buildFinderWindow(ctx: ctx, rect: finderRect, deskClip: deskR, sw: sw, isActive: isFront, hoveredID: hoveredID, layer: winLayer, zBase: zBase)
            } else if win == "settings" {
                buildSettingsWindow(ctx: ctx, rect: settingsRect, deskClip: deskR, sw: sw, isActive: isFront, hoveredID: hoveredID, layer: winLayer, zBase: zBase)
            } else if win == "about" {
                buildAboutZeroKitDialog(ctx: ctx, rect: aboutRect, deskClip: deskR, sw: sw, isActive: isFront, hoveredID: hoveredID, layer: winLayer, zBase: zBase)
            }
        }

        // 2D. INTERACTIVE BOTTOM DOCK (or 1984 Desktop Trash / 1997 Platinum Control Strip!)
        buildDock(ctx: ctx, deskR: deskR, sw: sw, hoveredID: hoveredID)

        // 2E. TOP macOS MENU BAR & LIVE DROPDOWN MENUS
        buildMenuBar(ctx: ctx, deskR: deskR, sw: sw, hoveredID: hoveredID)

        // Crisp outer desktop stage bezel drawn on top of menu bar & wallpaper (adaptive for Dark & Light Mode!)
        let bezelCol: SIMD4<Float> = (sw.w84 > 0.5)
            ? SIMD4(0, 0, 0, 1)
            : (ctx.hostIsLightMode ? SIMD4(0, 0, 0, 0.14) : SIMD4(1, 1, 1, 0.16))
        ctx.addRect(deskR, radiusPt: desktopCornerR, fill: .zero, border: bezelCol, borderWidthPt: sw.w84 > 0.5 ? 1.5 : 1.0, clipPt: deskR, layer: .overlay, bypassStyleTransform: true)
    }

    // MARK: - Top Locked-Modern Time Machine Scrubber

    func buildTopEraScrubber(ctx: RenderContext, barRect: CGRect, hoveredID: String?) {
        let syncSW = (!ctx.lockModernChrome && ctx.eraProgress < AppleUIEra.identityThreshold)
            ? AppleUIEra.semanticWeights(for: ctx.eraProgress, timeline: .macOS)
            : (w84: Float(0), w97: Float(0), w01: Float(0), w07: Float(0), w12: Float(0), w14: Float(0), w26: Float(1))
        let snowW = syncSW.w07
        let yosW = syncSW.w14
        let classic84W = syncSW.w84
        let flushF = min(1.0, snowW + yosW)
        let flushT = CGFloat(flushF)
        let glassW = max(0.0, 1.0 - flushF)

        // Continuous backdrop morph: floating 23pt Liquid Glass capsule <-> full-bleed 0pt Snow Leopard / Yosemite scope bar.
        // Zero hard `> 0.45` boolean pop anywhere along the 1984..2026 timeline!
        let barRadius: Float = 23.0 * glassW
        if glassW > 0.01 {
            ctx.addSoftShadow(barRect, radiusPt: barRadius, sigmaPt: 14, offsetYPt: 5, color: SIMD4(0, 0, 0, (ctx.hostIsLightMode ? 0.10 : 0.32) * glassW), layer: .glassChrome)
            ctx.addLiquidGlass(barRect, radiusPt: barRadius, opacity: glassW, layer: .glassChrome)
        }
        if snowW > 0.01 {
            ctx.addRect(barRect, radiusPt: barRadius, fill: SIMD4<Float>(0.894, 0.894, 0.900, 1), fillBottom: SIMD4<Float>(0.812, 0.812, 0.820, 1), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: barRect.minX, y: barRect.minY, width: barRect.width, height: 1.0), fill: SIMD4<Float>(1, 1, 1, 0.75), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: barRect.minX, y: barRect.maxY - 1.0, width: barRect.width, height: 1.0), fill: SIMD4<Float>(0.494, 0.494, 0.510, 1), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
        }
        if yosW > 0.01 {
            let yosScopeTop = ctx.hostIsLightMode ? SIMD4<Float>(0.957, 0.957, 0.965, 1) : SIMD4<Float>(0.173, 0.176, 0.196, 1)
            let yosScopeBot = ctx.hostIsLightMode ? SIMD4<Float>(0.914, 0.914, 0.925, 1) : SIMD4<Float>(0.145, 0.149, 0.169, 1)
            let yosScopeRule = ctx.hostIsLightMode ? SIMD4<Float>(0.769, 0.769, 0.784, 1) : SIMD4<Float>(1, 1, 1, 0.11)
            ctx.addRect(barRect, radiusPt: barRadius, fill: yosScopeTop, fillBottom: yosScopeBot, opacity: yosW, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: barRect.minX, y: barRect.maxY - 1.0, width: barRect.width, height: 1.0), fill: yosScopeRule, opacity: yosW, layer: .glassChrome, bypassStyleTransform: true)
        }

        // Continuous button height & radius, AND keep `barRect.minX + sideInset` 100% invariant of `flushT`!
        // Since `barPadX = 14 * (1 - flushT)`, `sideInset = 8 + 14 * flushT` guarantees `barRect.minX + sideInset == stage.minX + 22`
        // for EVERY `eraProgress` -> the scrubber track never shifts a single pixel horizontally while dragging!
        let btnH: CGFloat = 30.0 * (1.0 - flushT) + 24.0 * flushT
        let btnY: CGFloat = barRect.midY - btnH * 0.5
        let btnR: Float = 15.0 * glassW + 4.0 * yosW + 3.5 * snowW
        let sideInset: CGFloat = 8.0 + 14.0 * flushT

        // Left: Auto-Tour button
        let tourBtnR = CGRect(x: barRect.minX + sideInset, y: btnY, width: 84, height: btnH)
        ctx.eraButton(
            id: "tm_era_tour",
            rect: tourBtnR,
            label: eraTour.isRunning ? "Stop" : "Tour",
            symbol: eraTour.isRunning ? "stop.fill" : "play.fill",
            style: eraTour.isRunning ? .accent : (flushF > 0.5 ? .subtle : .primary),
            isSelected: eraTour.isRunning,
            isHovered: hoveredID == "tm_era_tour",
            accessibilityLabel: eraTour.isRunning ? "Stop 40-Year Tour" : "Play 40-Year Tour",
            fontSizePt: 11.5,
            radiusPt: btnR,
            layer: .glassChrome,
            zOrder: 120
        )

        // Right: Reset Windows button + Sync Style toggle + Active Era Badge
        let resetW: CGFloat = 86
        let resetR = CGRect(x: barRect.maxX - resetW - sideInset, y: btnY, width: resetW, height: btnH)
        ctx.eraButton(
            id: "tm_reset_windows",
            rect: resetR,
            label: "Reset",
            symbol: "arrow.counterclockwise",
            style: .subtle,
            isHovered: hoveredID == "tm_reset_windows",
            fontSizePt: 11.5,
            radiusPt: btnR,
            layer: .glassChrome,
            zOrder: 120
        )

        let syncW: CGFloat = 106
        let syncR = CGRect(x: resetR.minX - syncW - 6, y: btnY, width: syncW, height: btnH)
        ctx.eraButton(
            id: "tm_toggle_vortex",
            rect: syncR,
            label: "Sync Style",
            symbol: "arrow.triangle.2.circlepath",
            style: temporalVortexEnabled ? .accent : .subtle,
            isSelected: temporalVortexEnabled,
            isHovered: hoveredID == "tm_toggle_vortex",
            role: .toggle,
            accessibilityLabel: "Sync Time Machine Style With Main Window",
            fontSizePt: 11.5,
            radiusPt: btnR,
            layer: .glassChrome,
            zOrder: 120
        )

        let eraInfo = AppleUIEra.nearest(to: eraProgress)
        let badgeW: CGFloat = 162
        let badgeX = syncR.minX - badgeW - 8
        if snowW > 0.02 {
            ctx.drawText(eraInfo.fullLabel, xPt: Float(badgeX), yPt: Float(barRect.midY - 7.5) + 0.9, role: .semibold, sizePt: 12.5, color: SIMD4(1, 1, 1, 0.68 * snowW), maxWidthPt: badgeW, layer: .glassChrome)
        }
        let snowInk = SIMD4<Float>(0.125, 0.125, 0.135, 0.98)
        let badgeCol = ctx.palette.textPrimary * (1.0 - snowW) + snowInk * snowW
        ctx.drawText(eraInfo.fullLabel, xPt: Float(badgeX), yPt: Float(barRect.midY - 7.5), role: .semibold, sizePt: 12.5, color: badgeCol, maxWidthPt: badgeW, layer: .glassChrome)

        // Center: Continuous 6-Stop Scrubber Track (`1984 · 1997 · 2001 · 2009 · 2014 · 2026`)
        let trackL = tourBtnR.maxX + 20
        let trackRMax = badgeX - 20
        let trackW = max(180, trackRMax - trackL)
        let trackY = barRect.minY + 14
        let trackH: CGFloat = 5.0 * CGFloat(glassW) + 3.0 * CGFloat(yosW) + 4.5 * CGFloat(snowW)
        let trackR = CGRect(x: trackL, y: trackY - trackH * 0.5, width: trackW, height: trackH)
        eraTrackRect = trackR
        let displayEra: Float = eraProgress >= AppleUIEra.identityThreshold ? AppleUIEra.maxProgress : eraProgress
        let frac = CGFloat(max(0, min(1, displayEra / AppleUIEra.maxProgress)))

        // Smoothly crossfade track materials across Modern Glass / 1984 1-bit / 2009 Snow Leopard / 2014 Yosemite!
        let modernTrackW = max(0.0, glassW - classic84W)
        if modernTrackW > 0.01 {
            ctx.addRect(trackR, radiusPt: Float(trackH * 0.5), fill: ctx.palette.borderStrong, opacity: modernTrackW, layer: .glassChrome)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: max(6, trackW * frac), height: trackH), radiusPt: Float(trackH * 0.5), fill: ctx.palette.accent, opacity: modernTrackW, layer: .glassChrome)
        }
        if classic84W > 0.01 {
            ctx.addRect(trackR, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.0, opacity: classic84W, layer: .glassChrome, materialTag: 1.0, bypassStyleTransform: true)
            if frac > 0.005 {
                ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: max(4, trackW * frac), height: trackR.height), radiusPt: 0, fill: SIMD4<Float>(0, 0, 0, 1), opacity: classic84W, layer: .glassChrome, bypassStyleTransform: true)
            }
        }
        if snowW > 0.01 {
            ctx.addRect(trackR.offsetBy(dx: 0, dy: 0.9), radiusPt: 2.25, fill: SIMD4<Float>(1, 1, 1, 0.55), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(trackR, radiusPt: 2.25, fill: SIMD4<Float>(0.557, 0.557, 0.573, 1), fillBottom: SIMD4<Float>(0.784, 0.784, 0.800, 1), border: SIMD4<Float>(0.478, 0.478, 0.494, 1), borderWidthPt: 0.75, opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
        }
        if yosW > 0.01 {
            let yosTrack = ctx.hostIsLightMode ? SIMD4<Float>(0.68, 0.69, 0.72, 1) : SIMD4<Float>(0.48, 0.50, 0.55, 1)
            ctx.addRect(trackR, radiusPt: 1.5, fill: yosTrack, opacity: yosW, layer: .glassChrome, bypassStyleTransform: true)
        }

        for era in AppleUIEra.allCases {
            let t = CGFloat(era.progress / AppleUIEra.maxProgress)
            let tx = trackR.minX + t * trackW
            let isNear = (era == eraInfo)
            if glassW > 0.01 {
                ctx.addRect(CGRect(x: tx - 1, y: trackR.midY - 4.5, width: 2, height: 9), radiusPt: 1, fill: isNear ? ctx.palette.accent : ctx.palette.textMuted, opacity: glassW, layer: .glassChrome)
            }
            if snowW > 0.01 {
                ctx.addRect(CGRect(x: tx + 0.5, y: trackR.maxY + 2.5, width: 1.0, height: 5.0), fill: SIMD4<Float>(1, 1, 1, 0.55), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: tx - 0.5, y: trackR.maxY + 2.5, width: 1.0, height: 5.0), fill: SIMD4<Float>(0.369, 0.369, 0.384, 1), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
            }
            if yosW > 0.01 {
                let yosTick = ctx.hostIsLightMode ? SIMD4<Float>(0.62, 0.62, 0.65, 1) : SIMD4<Float>(0.50, 0.52, 0.56, 1)
                ctx.addRect(CGRect(x: tx - 0.5, y: trackR.maxY + 3.0, width: 1.0, height: 4.0), fill: yosTick, opacity: yosW, layer: .glassChrome, bypassStyleTransform: true)
            }
            let yw = Float(ctx.atlas.measureWidth(text: era.yearLabel, role: isNear ? .semibold : .regular, sizePt: 10))
            let yrY: CGFloat = barRect.minY + 27.0 - 1.5 * CGFloat(snowW)
            if snowW > 0.02 {
                ctx.drawText(era.yearLabel, xPt: Float(tx) - yw * 0.5, yPt: Float(yrY) + 0.8, role: isNear ? .semibold : .regular, sizePt: 10, color: SIMD4(1, 1, 1, 0.60 * snowW), layer: .glassChrome)
            }
            let nearCol = ctx.palette.textPrimary * (1.0 - snowW) + SIMD4<Float>(0.10, 0.10, 0.12, 1) * snowW
            let farCol = ctx.palette.textSecondary * (1.0 - snowW) + SIMD4<Float>(0.32, 0.32, 0.35, 1) * snowW
            ctx.drawText(era.yearLabel, xPt: Float(tx) - yw * 0.5, yPt: Float(yrY), role: isNear ? .semibold : .regular, sizePt: 10, color: isNear ? nearCol : farCol, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: "tm_era_\(era.rawValue)", rectPt: CGRect(x: tx - 24, y: barRect.minY + 20, width: 48, height: 22), zOrder: 122, role: .button, label: era.fullLabel, isSelected: isNear))
        }

        let isSnowScope = snowW > 0.5 && snowW > yosW
        let effKnobEra = ctx.lockModernChrome ? AppleUIEra.maxProgress : eraProgress
        let isModernGlassKnob = effKnobEra > 4.5
        let knobW: CGFloat = 15.0 * CGFloat(snowW) + ((isDraggingEraScrubber && isModernGlassKnob) ? 24.0 : 16.0) * CGFloat(1.0 - snowW)
        let knobH: CGFloat = 15.0 * CGFloat(snowW) + ((isDraggingEraScrubber && isModernGlassKnob) ? 19.0 : 16.0) * CGFloat(1.0 - snowW)
        let knobX = trackR.minX + frac * trackW
        let knobR = CGRect(x: knobX - knobW * 0.5, y: trackR.midY - knobH * 0.5, width: knobW, height: knobH)
        if isDraggingEraScrubber && isModernGlassKnob && !ctx.suppressesGlassLiftLens && !ctx.reduceTransparency {
            ctx.addLiftLens(knobR, radiusPt: Float(knobH * 0.5), style: .controlKnob, lift: 1.0, layer: .glassChrome)
        } else if isSnowScope {
            ctx.drawSnowLeopardTickThumb(centerX: knobX, trackMidY: trackR.midY, isDragging: isDraggingEraScrubber, layer: .glassChrome)
        } else {
            ctx.addSoftShadow(knobR, radiusPt: 8, sigmaPt: 3, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.30), layer: .glassChrome)
            ctx.addRect(knobR, radiusPt: 8, fill: SIMD4(1, 1, 1, 0.98), border: ctx.palette.borderStrong, borderWidthPt: 0.75, layer: .glassChrome)
        }
        ctx.registerHit(HitRegion(id: "tm_era_track", rectPt: trackR.insetBy(dx: -8, dy: -8), zOrder: 121, role: .slider, label: "Time Machine Era Slider", value: eraInfo.fullLabel, numericValue: Double(eraProgress), numericRange: 0...Double(AppleUIEra.maxProgress)))
    }

}
