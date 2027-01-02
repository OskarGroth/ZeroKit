#if os(macOS)
import AppKit
import ZeroKitCore
import simd

/// Identifies one of the three macOS window control buttons rendered by `ZeroKitWindowStoplights`.
public enum ZeroKitWindowStoplightKind: Int, CaseIterable, Sendable {
    case close = 0
    case minimize = 1
    case zoom = 2
}

/// Configurable geometry and behavior for `ZeroKitWindow.enableCustomWindowChrome(_:)`.
///
/// Gives macOS ZeroKit apps full control over continuous window corner radius and pure-Metal
/// stoplight placement while keeping macOS's native active/inactive WindowServer drop shadow,
/// specular outer rim, outside-edge perimeter resize, `Window > Move & Resize` tiling, and
/// Full Screen menu bar reveal — with zero `NSToolbar` and zero private AppKit selectors.
public struct ZeroKitWindowChromeStyle: Equatable, Sendable {
    /// Default floating window corner radius matching macOS 27 (`22pt`), macOS 26 (`26pt`),
    /// and macOS 15 or earlier (`10pt`).
    public static var defaultFloatingCornerRadiusPt: CGFloat {
        if #available(macOS 27.0, *) { return 22 }
        if #available(macOS 26.0, *) { return 26 }
        return 10
    }

    /// Continuous corner radius applied to `contentView.layer` while floating (`0pt` in Full Screen).
    public var cornerRadiusPt: CGFloat
    /// Top chrome bar height in points used for inactive-window drag/focus routing.
    public var topBarHeightPt: CGFloat
    /// Top-left origin of the close stoplight in flipped top-left window coordinates (never RTL-flipped).
    public var stoplightOriginPt: CGPoint
    /// Diameter of each circular stoplight button in points.
    public var stoplightDiameterPt: CGFloat
    /// Horizontal center-to-center spacing between adjacent stoplights in points.
    public var stoplightPitchPt: CGFloat
    /// Whether `ZeroKitWindow` tracks and exposes custom pure-Metal stoplights while floating.
    public var showsCustomStoplights: Bool

    public init(
        cornerRadiusPt: CGFloat = ZeroKitWindowChromeStyle.defaultFloatingCornerRadiusPt,
        topBarHeightPt: CGFloat = 52,
        stoplightOriginPt: CGPoint = CGPoint(x: 19, y: 19),
        stoplightDiameterPt: CGFloat = 14,
        stoplightPitchPt: CGFloat = 23,
        showsCustomStoplights: Bool = true
    ) {
        self.cornerRadiusPt = max(0, cornerRadiusPt)
        self.topBarHeightPt = max(0, topBarHeightPt)
        self.stoplightOriginPt = stoplightOriginPt
        self.stoplightDiameterPt = max(8, stoplightDiameterPt)
        self.stoplightPitchPt = max(stoplightDiameterPt + 2, stoplightPitchPt)
        self.showsCustomStoplights = showsCustomStoplights
    }

    /// Standard macOS 26/27 unified-toolbar chrome preset (`52pt` top bar, stoplights centered at `y = 26pt`).
    public static var macOSUnified: ZeroKitWindowChromeStyle {
        ZeroKitWindowChromeStyle()
    }

    /// Frames of `[close, minimize, zoom]` in top-left window coordinates (never RTL-flipped).
    public var stoplightFramesPt: [CGRect] {
        [
            CGRect(x: stoplightOriginPt.x, y: stoplightOriginPt.y, width: stoplightDiameterPt, height: stoplightDiameterPt),
            CGRect(x: stoplightOriginPt.x + stoplightPitchPt, y: stoplightOriginPt.y, width: stoplightDiameterPt, height: stoplightDiameterPt),
            CGRect(x: stoplightOriginPt.x + stoplightPitchPt * 2, y: stoplightOriginPt.y, width: stoplightDiameterPt, height: stoplightDiameterPt)
        ]
    }

    /// Padded bounding box enclosing all three stoplights for simultaneous group hover reveal and drag exclusion.
    public var stoplightGroupRectPt: CGRect {
        CGRect(
            x: stoplightOriginPt.x - 4,
            y: stoplightOriginPt.y - 4,
            width: stoplightPitchPt * 2 + stoplightDiameterPt + 8,
            height: stoplightDiameterPt + 8
        )
    }
}

/// Zero-drawing passthrough view filling AppKit's 32pt `NSTitlebarView` while floating so
/// `NSThemeFrame`'s WindowServer drag region excludes our Metal top bar without disabling
/// `window.isMovable` (preserving `Window > Move & Resize`, `Fn+⌃` tiling, native drop shadow,
/// and native specular outer rim). Every click passes through `hitTest -> nil` to `ZeroKitCanvasView`.
@MainActor
internal final class ZeroKitTitlebarDragBlockerView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
}

/// Lightweight `.activeAlways` tracking-area host covering `ZeroKitWindowChromeStyle.stoplightGroupRectPt`
/// so hovering custom Metal stoplights reveals active colors and glyphs even while the window is inactive
/// (matching native macOS). Returns `nil` from `hitTest` and draws zero pixels.
@MainActor
internal final class ZeroKitStoplightHoverTrackingView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

// MARK: - Pure-Metal ZeroKit Window Stoplights

/// Calibrated pure-Metal macOS close / minimize / fullscreen-zoom window buttons rendered directly
/// inside a `ZeroKitCanvasView` frame (zero AppKit `NSButton` subviews).
///
/// Works seamlessly with `ZeroKitWindow.enableCustomWindowChrome(_:)`:
/// - Simultaneous group hover reveal (including when the window is inactive via `.activeAlways` tracking)
/// - Graphite accent support (`AppleAquaColorVariant == 6`)
/// - Option-key `+` (Zoom) vs diagonal arrows (Enter Full Screen) live glyph swap
/// - Respects window `styleMask` (`.closable`, `.miniaturizable`, `.resizable` / `.fullScreenPrimary`)
/// - Registers VoiceOver AX `HitRegion`s with `isInteractive: false` so modal Tab focus traps & Tab order stay clean
@MainActor
public final class ZeroKitWindowStoplights {
    public static let actionPrefix = "zk:stoplight:"
    public static let closeActionID = "\(actionPrefix)close"
    public static let minimizeActionID = "\(actionPrefix)minimize"
    public static let zoomActionID = "\(actionPrefix)zoom"

    public private(set) var groupHoverAlpha: Float = 0
    private var groupHoverTarget: Float = 0

    public init() {}

    /// Returns `true` when `pointPt` (top-left window coordinates) lies inside the active custom
    /// stoplight group bounding rect on `window`. Use this to exclude stoplights from `isWindowDragRegion`.
    public static func containsGroup(pointPt: CGPoint, window: NSWindow?) -> Bool {
        guard let zkw = window as? ZeroKitWindow,
              zkw.showsCustomStoplights,
              let style = zkw.customChromeStyle else { return false }
        return style.stoplightGroupRectPt.contains(pointPt)
    }

    /// Dispatches a stoplight action ID (`closeActionID`, `minimizeActionID`, `zoomActionID`) on `window`.
    @discardableResult
    public static func handleAction(
        _ actionID: String,
        window: NSWindow?,
        modifiers: KeyModifiers = []
    ) -> Bool {
        guard let window else { return false }
        switch actionID {
        case closeActionID:
            guard window.styleMask.contains(.closable) else { return false }
            window.performClose(nil)
            return true
        case minimizeActionID:
            guard window.styleMask.contains(.miniaturizable) else { return false }
            window.miniaturize(nil)
            return true
        case zoomActionID:
            if modifiers.contains(.option) {
                guard window.styleMask.contains(.resizable) else { return false }
                window.performZoom(nil)
            } else if window.collectionBehavior.contains(.fullScreenPrimary) {
                window.toggleFullScreen(nil)
            } else if window.styleMask.contains(.resizable) {
                window.performZoom(nil)
            } else {
                return false
            }
            return true
        default:
            return false
        }
    }

    /// Advances the 75ms stoplight hover/glyph fade animation. Returns `true` whenever `groupHoverAlpha`
    /// changed (including the final arrival frame) so the settled state is always rendered.
    public func step(dt: Float, reduceMotion: Bool) -> Bool {
        let clampedDt = min(max(dt, 1.0 / 240.0), 1.0 / 20.0)
        if abs(groupHoverAlpha - groupHoverTarget) > 0.004 {
            let stepT: Float = reduceMotion ? 1.0 : min(1.0, clampedDt / 0.075)
            groupHoverAlpha += (groupHoverTarget > groupHoverAlpha ? stepT : -stepT)
            groupHoverAlpha = max(0, min(1, groupHoverAlpha))
            if abs(groupHoverAlpha - groupHoverTarget) <= 0.004 {
                groupHoverAlpha = groupHoverTarget
            }
            return true
        }
        return false
    }

    /// Emits the three pure-Metal stoplight circles, hover glyphs, and non-Tab-intrusive AX hit regions
    /// into `ctx` whenever `window` is a `ZeroKitWindow` with `showsCustomStoplights == true`.
    public func buildScene(
        ctx: RenderContext,
        window: NSWindow?,
        isLightMode: Bool,
        pointerPt: CGPoint? = nil,
        layer: RenderLayer = .shellMenuOverlay,
        zOrder: Int = 6000
    ) {
        guard let zkw = window as? ZeroKitWindow,
              zkw.showsCustomStoplights,
              let style = zkw.customChromeStyle,
              ctx.activeOpacity > 0.002 else {
            groupHoverTarget = 0
            groupHoverAlpha = 0
            return
        }

        let frames = style.stoplightFramesPt
        let groupRect = style.stoplightGroupRectPt
        let isActive = zkw.isKeyWindow || zkw.isMainWindow
        let isGraphite = UserDefaults.standard.integer(forKey: "AppleAquaColorVariant") == 6
        let optionHeld = NSEvent.modifierFlags.contains(.option)

        let pointerInGroup = pointerPt.map { groupRect.contains($0) } ?? false
        let groupHovered = pointerInGroup || zkw.isStoplightGroupHovered || zkw.trackedStoplight != nil
        groupHoverTarget = groupHovered ? 1.0 : 0.0

        let showColor = isActive || groupHoverAlpha > 0.01
        let colorBlend: Float = isActive ? 1.0 : groupHoverAlpha
        let inactiveFill = isLightMode
            ? SIMD4<Float>(0, 0, 0, 0.12)
            : SIMD4<Float>(1, 1, 1, 0.17)
        let inactiveRim = isLightMode
            ? SIMD4<Float>(0, 0, 0, 0.08)
            : SIMD4<Float>(1, 1, 1, 0.09)

        let canClose = zkw.styleMask.contains(.closable)
        let canMinimize = zkw.styleMask.contains(.miniaturizable)
        let canFullScreen = zkw.collectionBehavior.contains(.fullScreenPrimary)
        let canZoom = zkw.styleMask.contains(.resizable) || canFullScreen
        let zoomUsesPlus = optionHeld || !canFullScreen

        let graphiteFill = SIMD4<Float>(0.557, 0.557, 0.576, 1.0)
        let graphiteRim = SIMD4<Float>(0.42, 0.42, 0.44, 0.60)
        let graphiteGlyph = SIMD4<Float>(0.16, 0.16, 0.18, 0.85)
        let diameterScale = max(0.5, Float(style.stoplightDiameterPt / 14.0))

        struct Spec {
            let kind: ZeroKitWindowStoplightKind
            let rect: CGRect
            let hitID: String
            let actionID: String
            let label: String
            let enabled: Bool
            let activeFill: SIMD4<Float>
            let activeRim: SIMD4<Float>
            let glyphColor: SIMD4<Float>
            let symbol: String
            let symbolSizePt: CGFloat
        }

        let specs: [Spec] = [
            Spec(
                kind: .close,
                rect: frames[0],
                hitID: "ax-\(Self.closeActionID)",
                actionID: Self.closeActionID,
                label: "Close",
                enabled: canClose,
                activeFill: isGraphite ? graphiteFill : SIMD4<Float>(1.0, 0.373, 0.341, 1.0),
                activeRim: isGraphite ? graphiteRim : SIMD4<Float>(0.85, 0.22, 0.19, 0.55),
                glyphColor: isGraphite ? graphiteGlyph : SIMD4<Float>(0.32, 0.02, 0.02, 0.82),
                symbol: "xmark",
                symbolSizePt: CGFloat(7.5 * diameterScale)
            ),
            Spec(
                kind: .minimize,
                rect: frames[1],
                hitID: "ax-\(Self.minimizeActionID)",
                actionID: Self.minimizeActionID,
                label: "Minimize",
                enabled: canMinimize,
                activeFill: isGraphite ? graphiteFill : SIMD4<Float>(0.996, 0.737, 0.180, 1.0),
                activeRim: isGraphite ? graphiteRim : SIMD4<Float>(0.84, 0.57, 0.06, 0.55),
                glyphColor: isGraphite ? graphiteGlyph : SIMD4<Float>(0.44, 0.24, 0.0, 0.82),
                symbol: "minus",
                symbolSizePt: CGFloat(7.5 * diameterScale)
            ),
            Spec(
                kind: .zoom,
                rect: frames[2],
                hitID: "ax-\(Self.zoomActionID)",
                actionID: Self.zoomActionID,
                label: zoomUsesPlus ? "Zoom" : "Enter Full Screen",
                enabled: canZoom,
                activeFill: isGraphite ? graphiteFill : SIMD4<Float>(0.157, 0.784, 0.251, 1.0),
                activeRim: isGraphite ? graphiteRim : SIMD4<Float>(0.08, 0.60, 0.15, 0.55),
                glyphColor: isGraphite ? graphiteGlyph : SIMD4<Float>(0.02, 0.31, 0.04, 0.84),
                symbol: zoomUsesPlus ? "plus" : "arrow.up.left.and.arrow.down.right",
                symbolSizePt: CGFloat((zoomUsesPlus ? 7.8 : 7.0) * diameterScale)
            )
        ]

        let radiusPt = Float(style.stoplightDiameterPt * 0.5)
        for spec in specs {
            let isPressed = spec.enabled && zkw.trackedStoplight == spec.kind && zkw.isTrackedStoplightInside
            let pressMult: Float = isPressed ? 0.78 : 1.0

            let baseFill: SIMD4<Float>
            let baseRim: SIMD4<Float>
            if spec.enabled && showColor {
                let cFill = SIMD4<Float>(
                    spec.activeFill.x * pressMult,
                    spec.activeFill.y * pressMult,
                    spec.activeFill.z * pressMult,
                    spec.activeFill.w
                )
                baseFill = inactiveFill + (cFill - inactiveFill) * colorBlend
                baseRim = inactiveRim + (spec.activeRim - inactiveRim) * colorBlend
            } else {
                baseFill = inactiveFill
                baseRim = inactiveRim
            }

            ctx.addRect(
                spec.rect,
                radiusPt: radiusPt,
                fill: baseFill,
                border: baseRim,
                borderWidthPt: 0.5,
                layer: layer
            )

            if spec.enabled && groupHoverAlpha > 0.01 {
                let glyphCol = SIMD4<Float>(
                    spec.glyphColor.x,
                    spec.glyphColor.y,
                    spec.glyphColor.z,
                    spec.glyphColor.w * groupHoverAlpha
                )
                ctx.drawSymbol(
                    spec.symbol,
                    centerXPt: Float(spec.rect.midX),
                    centerYPt: Float(spec.rect.midY),
                    pointSize: spec.symbolSizePt,
                    role: .bold,
                    color: glyphCol,
                    layer: layer
                )
            }

            // `isInteractive: false` keeps VoiceOver discovery intact while excluding traffic lights
            // from the standard keyboard Tab loop and modal focus traps (matching native macOS).
            ctx.registerHit(HitRegion(
                id: spec.hitID,
                actionID: spec.actionID,
                rectPt: spec.rect,
                zOrder: zOrder,
                role: .button,
                label: spec.label,
                isEnabled: spec.enabled,
                isInteractive: false,
                cursor: .arrow
            ))
        }
    }
}
#endif
