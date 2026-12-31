import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import Metal
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
import simd

/// Copy-and-own Pure-`ZeroKitCore` Blueprint: Wet-Ink & Gyro-Foil Stamp Studio (`zerokit add stamp-studio`).
///
/// Zero AppKit / UIKit / SwiftUI. Showcases custom Metal `ShaderEffect` passes inside
/// `CompositorRenderHooks.preGlass` with:
/// - **6 original Apple-inspired commemorative *eki* / seal stamps** rasterized once at 512×512
///   into a 4-channel `.rgba8Unorm` GPU atlas:
///   - `R`: bold, high-contrast single-ink rubber relief mask with generous negative space
///   - `G`: Gaussian capillary-bleed & hot-foil emboss distance field
///   - `B`: morphologically eroded inner core (`R - B` yields exact inner-edge wet ink pooling!)
///   - `A`: crisp outer die-cut vinyl sticker silhouette for Photo Memory mode
/// - **3 reactive substrates:**
///   - **Ticket Guilloché:** warm archival railway ticket paper with procedural guilloché waves,
///     perforation notches, and paper tooth that peeks authentically through ink dry spots
///   - **Obsidian Card:** dark collector cardstock with warm gold filigree for maximum foil contrast
///   - **Photo Memory:** switches automatically to a crisp white die-cut sticker border + soft drop
///     shadow so stamps stay 100% legible over photography
/// - **Tactile Press-and-Hold Ink Transfer:** overdamped firm slam-in (no rubbery bounce), live
///   hold-duration → ink-transfer ease-out saturation curve (quick tap = patchy vintage press;
///   0.6–1.2s hold = deeply soaked rich impression), per-stamp ±3–6° tilt + directional hand-pressure
///   ramp, two-scale noise (low-frequency pad wear + high-frequency paper tooth), inner-edge pooling,
///   and a ~450ms post-lift glossy-to-matte drying settle.
/// - **120 Hz Gyro-Driven Metallic Foils:** Champagne Gold, Rose Gold, Liquid Silver, and Holo Prism
///   driven natively in the same Metal shader via iOS CoreMotion attitude or macOS pointer parallax.
public final class StampStudioBlueprint {
    // MARK: - Stamp Designs (6 Crisp, High-Contrast Apple-Inspired Stamps)

    public enum StampDesign: Int, CaseIterable, Sendable {
        case hello84 = 0
        case applePark = 1
        case silicon = 2
        case aqua = 3
        case metalForge = 4
        case cupertino = 5

        public var title: String {
            switch self {
            case .hello84: return "Hello '84"
            case .applePark: return "Apple Park"
            case .silicon: return "Silicon M"
            case .aqua: return "Aqua '01"
            case .metalForge: return "Metal 3"
            case .cupertino: return "Cupertino"
            }
        }

        public var symbol: String {
            switch self {
            case .hello84: return "desktopcomputer"
            case .applePark: return "circle.dashed"
            case .silicon: return "cpu"
            case .aqua: return "drop.fill"
            case .metalForge: return "cube.transparent"
            case .cupertino: return "sparkles"
            }
        }
    }

    // MARK: - Ink & Foil Finishes (6 Wet Inks + 4 Gyro-Reactive Foils)

    public enum StampFinish: Int, CaseIterable, Sendable {
        case vermilion = 0
        case indigo = 1
        case matcha = 2
        case sakura = 3
        case plum = 4
        case sumi = 5
        case champagne = 6
        case roseGold = 7
        case silver = 8
        case holoPrism = 9

        public static let wetInks: [StampFinish] = [.vermilion, .indigo, .matcha, .sakura, .plum, .sumi]
        public static let metallicFoils: [StampFinish] = [.champagne, .roseGold, .silver, .holoPrism]

        public var title: String {
            switch self {
            case .vermilion: return "Vermilion"
            case .indigo: return "Indigo"
            case .matcha: return "Matcha"
            case .sakura: return "Sakura"
            case .plum: return "Plum"
            case .sumi: return "Sumi"
            case .champagne: return "Champagne"
            case .roseGold: return "Rose Gold"
            case .silver: return "Silver"
            case .holoPrism: return "Holo Prism"
            }
        }

        public var shortTitle: String {
            switch self {
            case .vermilion: return "Red"
            case .indigo: return "Indigo"
            case .matcha: return "Matcha"
            case .sakura: return "Sakura"
            case .plum: return "Plum"
            case .sumi: return "Sumi"
            case .champagne: return "Champagne"
            case .roseGold: return "Rose"
            case .silver: return "Silver"
            case .holoPrism: return "Holo"
            }
        }

        public var isFoil: Bool { shaderFinishKind > 0.5 }

        /// 0 = wet ink, 1 = champagne, 2 = roseGold, 3 = silver, 4 = holoPrism.
        public var shaderFinishKind: Float {
            switch self {
            case .vermilion, .indigo, .matcha, .sakura, .plum, .sumi: return 0.0
            case .champagne: return 1.0
            case .roseGold: return 2.0
            case .silver: return 3.0
            case .holoPrism: return 4.0
            }
        }

        public var swatchRGBA: SIMD4<Float> {
            switch self {
            case .vermilion: return SIMD4(0.83, 0.16, 0.15, 1.0)
            case .indigo: return SIMD4(0.11, 0.27, 0.56, 1.0)
            case .matcha: return SIMD4(0.14, 0.43, 0.27, 1.0)
            case .sakura: return SIMD4(0.87, 0.33, 0.46, 1.0)
            case .plum: return SIMD4(0.41, 0.20, 0.58, 1.0)
            case .sumi: return SIMD4(0.15, 0.17, 0.21, 1.0)
            case .champagne: return SIMD4(0.93, 0.85, 0.70, 1.0)
            case .roseGold: return SIMD4(0.91, 0.65, 0.60, 1.0)
            case .silver: return SIMD4(0.86, 0.89, 0.93, 1.0)
            case .holoPrism: return SIMD4(0.74, 0.89, 0.99, 1.0)
            }
        }

        public var swatchSecondaryRGBA: SIMD4<Float> {
            switch self {
            case .champagne: return SIMD4(0.76, 0.63, 0.42, 1.0)
            case .roseGold: return SIMD4(0.72, 0.42, 0.38, 1.0)
            case .silver: return SIMD4(0.56, 0.62, 0.70, 1.0)
            case .holoPrism: return SIMD4(0.92, 0.64, 0.96, 1.0)
            default: return swatchRGBA
            }
        }
    }

    public enum PaperStock: Int, CaseIterable, Sendable {
        case ticketGuilloche = 0
        case obsidianCard = 1
        case photoMemory = 2

        public var title: String {
            switch self {
            case .ticketGuilloche: return "Ticket"
            case .obsidianCard: return "Obsidian"
            case .photoMemory: return "Photo"
            }
        }

        public var next: PaperStock {
            let all = Self.allCases
            return all[(rawValue + 1) % all.count]
        }
    }

    public struct PlacedStamp: Sendable {
        public let design: StampDesign
        public let finish: StampFinish
        public var posNorm: SIMD2<Float>
        public var radiusNorm: Float
        public var rotation: Float
        public var wetness: Float
        public var peakWetness: Float
        public var pressProgress: Float
        public var isHeld: Bool
        public var holdDuration: Float
        public var inkTransfer: Float // 0.16 (whisper-light dry tap) -> 1.0 (rich uniform soaked hold)
        public var postLiftAge: Float
        public var ageSec: Float
        public let seed: Float
        public let pressure: Float
        public let pressureAngle: Float
        public let padJitter: Float
        public var notifiedSaturation: Bool
    }

    // MARK: - GPU Uniform Layout (BitwiseCopyable, < 2.1 KB total)

    public struct StampGPUInstance: BitwiseCopyable, Sendable {
        public var posNorm: SIMD2<Float>
        public var radiusNorm: Float
        public var rotation: Float
        public var colorRGBA: SIMD4<Float>
        public var meta0: SIMD4<Float> // (atlasIdx, wetness, pressProgress, finishKind)
        public var meta1: SIMD4<Float> // (seed, effectiveTransfer, shimmer, pressureAngle)
        public var meta2: SIMD4<Float> // (isHeld, postLiftAge, holdDuration, padJitter)

        public static let empty = StampGPUInstance(
            posNorm: .zero,
            radiusNorm: 0,
            rotation: 0,
            colorRGBA: .zero,
            meta0: .zero,
            meta1: .zero,
            meta2: .zero
        )
    }

    public static let maxGPUStamps: Int = 24

    public struct StampStageUniforms: BitwiseCopyable, Sendable {
        public var stageSizePt: SIMD2<Float>
        public var tilt: SIMD2<Float>
        public var time: Float
        public var paperMode: Float // 0 = Ticket Guilloche, 1 = Obsidian, 2 = Photo Memory
        public var stampCount: UInt32
        public var cornerRadiusPt: Float
        public var hoverPosNorm: SIMD2<Float>
        public var hoverRadiusNorm: Float
        public var hoverActive: Float
        public var photoAspect: Float
        public var hasPhotoTex: Float
        public var _pad0: Float = 0
        public var _pad1: Float = 0
        public var stamps: (
            StampGPUInstance, StampGPUInstance, StampGPUInstance, StampGPUInstance,
            StampGPUInstance, StampGPUInstance, StampGPUInstance, StampGPUInstance,
            StampGPUInstance, StampGPUInstance, StampGPUInstance, StampGPUInstance,
            StampGPUInstance, StampGPUInstance, StampGPUInstance, StampGPUInstance,
            StampGPUInstance, StampGPUInstance, StampGPUInstance, StampGPUInstance,
            StampGPUInstance, StampGPUInstance, StampGPUInstance, StampGPUInstance
        )

        public init(
            stageSizePt: SIMD2<Float>,
            tilt: SIMD2<Float>,
            time: Float,
            paperMode: Float,
            stampCount: UInt32,
            cornerRadiusPt: Float,
            hoverPosNorm: SIMD2<Float>,
            hoverRadiusNorm: Float,
            hoverActive: Float,
            photoAspect: Float,
            hasPhotoTex: Float,
            stampList: [StampGPUInstance]
        ) {
            self.stageSizePt = stageSizePt
            self.tilt = tilt
            self.time = time
            self.paperMode = paperMode
            self.stampCount = stampCount
            self.cornerRadiusPt = cornerRadiusPt
            self.hoverPosNorm = hoverPosNorm
            self.hoverRadiusNorm = hoverRadiusNorm
            self.hoverActive = hoverActive
            self.photoAspect = photoAspect
            self.hasPhotoTex = hasPhotoTex
            func at(_ i: Int) -> StampGPUInstance {
                i < stampList.count ? stampList[i] : .empty
            }
            self.stamps = (
                at(0), at(1), at(2), at(3), at(4), at(5), at(6), at(7),
                at(8), at(9), at(10), at(11), at(12), at(13), at(14), at(15),
                at(16), at(17), at(18), at(19), at(20), at(21), at(22), at(23)
            )
        }
    }

    // MARK: - Public Interactive State

    public var selectedDesign: StampDesign = .hello84
    public var selectedFinish: StampFinish = .vermilion
    public var paperStock: PaperStock = .ticketGuilloche

    public var wetnessSlider = SliderBehavior(id: "stamp_wetness", value: 0.90, range: 0.0...1.0, step: 0.05, largeStep: 0.2)
    public var pressureSlider = SliderBehavior(id: "stamp_pressure", value: 0.95, range: 0.45...1.20, step: 0.05, largeStep: 0.15)
    public var shimmerSlider = SliderBehavior(id: "stamp_shimmer", value: 1.05, range: 0.0...1.50, step: 0.05, largeStep: 0.25)

    /// Optional real photograph texture shown when `paperStock == .photoMemory` (stamps switch to die-cut sticker border!).
    public var photoTexture: MTLTexture?

    /// Enables gentle orbital shimmer drift on devices without a live gyroscope (macOS default: true).
    public var autoShimmer: Bool = true
    /// True while external gyroscope or MacBook lid-angle sensor is actively feeding `setExternalTilt`.
    public var isExternalGyroActive: Bool = false
    /// Optional human-readable label for the external tilt source (e.g. `"Lid 105°"` on MacBook Pro).
    public var externalTiltLabel: String? = nil
    /// Optional callback invoked when the user clicks the Tilt pill while an external tilt sensor is connected.
    public var onToggleTiltMode: (() -> Void)? = nil

    public private(set) var placedStamps: [PlacedStamp] = []
    public private(set) var stageRectPt: CGRect = .zero
    public private(set) var stageCornerRadiusPt: Float = 16.0
    public private(set) var currentTilt: SIMD2<Float> = SIMD2(0.18, -0.14)
    private var targetTilt: SIMD2<Float> = SIMD2(0.18, -0.14)
    private var hoverPosNorm: SIMD2<Float> = SIMD2(-1, -1)
    private var isHoveringStage: Bool = false
    private var activeHeldStampIndex: Int? = nil
    private var elapsedTime: Float = 0
    private var seedCounter: UInt32 = 19
    private var sliderTracks: [String: CGRect] = [:]
    public let controlState = ControlStateStore()

    /// Fired at decisive stamp contact (wire heavy haptic + damped wooden thud sound).
    public var onStampPressed: ((StampFinish) -> Void)?
    /// Fired when a held stamp reaches full ink saturation (~1.15s hold) for subtle confirmation haptic.
    public var onStampSaturated: (() -> Void)?
    /// Fired on finger/mouse lift when post-lift drying settle begins.
    public var onStampReleased: ((Float) -> Void)?

    // Cached Metal ShaderEffect + 3x2 .rgba8Unorm Stamp Atlas + 1x1 fallback photo texture
    private var cachedDeviceID: UInt64?
    private var shaderEffect: ShaderEffect?
    private var atlasTexture: MTLTexture?
    private var fallbackPhotoTexture: MTLTexture?

    public init() {
        loadWelcomeStamps()
    }

    // MARK: - Welcome Composition & Tactile Press-and-Hold Actions

    public func loadWelcomeStamps() {
        activeHeldStampIndex = nil
        placedStamps = [
            PlacedStamp(
                design: .hello84,
                finish: .vermilion,
                posNorm: SIMD2(0.29, 0.34),
                radiusNorm: 0.215,
                rotation: -0.075,
                wetness: 0.92,
                peakWetness: 0.95,
                pressProgress: 1.0,
                isHeld: false,
                holdDuration: 1.20,
                inkTransfer: 0.94,
                postLiftAge: 0.02,
                ageSec: 0.85,
                seed: 1.37,
                pressure: 0.98,
                pressureAngle: 0.55,
                padJitter: 0.62,
                notifiedSaturation: true
            ),
            PlacedStamp(
                design: .aqua,
                finish: .champagne,
                posNorm: SIMD2(0.71, 0.35),
                radiusNorm: 0.210,
                rotation: 0.068,
                wetness: 0.12,
                peakWetness: 0.25,
                pressProgress: 1.0,
                isHeld: false,
                holdDuration: 1.20,
                inkTransfer: 0.95,
                postLiftAge: 1.2,
                ageSec: 2.0,
                seed: 2.91,
                pressure: 0.98,
                pressureAngle: 2.45,
                padJitter: 0.48,
                notifiedSaturation: true
            ),
            PlacedStamp(
                design: .silicon,
                finish: .holoPrism,
                posNorm: SIMD2(0.49, 0.72),
                radiusNorm: 0.205,
                rotation: -0.058,
                wetness: 0.08,
                peakWetness: 0.25,
                pressProgress: 1.0,
                isHeld: false,
                holdDuration: 1.25,
                inkTransfer: 0.96,
                postLiftAge: 1.5,
                ageSec: 2.4,
                seed: 4.53,
                pressure: 0.96,
                pressureAngle: 4.10,
                padJitter: 0.71,
                notifiedSaturation: true
            )
        ]
    }

    /// Begins a decisive press-and-hold stamp impression at `pointPt` inside `stageRectPt`.
    /// Quick tap yields a dry, lightly textured impression; holding 0.6–1.2s saturates ink coverage + bleed!
    @discardableResult
    public func stamp(at pointPt: CGPoint) -> Bool {
        guard stageRectPt.width > 40, stageRectPt.height > 40, stageRectPt.contains(pointPt) else {
            return false
        }
        let nx = Float((pointPt.x - stageRectPt.minX) / stageRectPt.width)
        let ny = Float((pointPt.y - stageRectPt.minY) / stageRectPt.height)
        return stampNormalized(at: SIMD2(nx, ny), held: true)
    }

    @discardableResult
    public func stampNormalized(at posNorm: SIMD2<Float>, held: Bool = false) -> Bool {
        let cx = max(0.08, min(0.92, posNorm.x))
        let cy = max(0.10, min(0.90, posNorm.y))
        seedCounter &+= 1
        let h1 = hash01(seedCounter)
        let h2 = hash01(seedCounter &* 1664525 &+ 1013904223)
        let h3 = hash01(seedCounter &* 2246822519 &+ 3266489917)

        // Authentic ±3° to ±6.5° natural hand-stamp tilt (varied per impression so no two stamps feel cloned)
        let sign: Float = ((seedCounter & 1) == 0) ? 1.0 : -1.0
        let rotMag: Float = 0.048 + h1 * 0.066 // ~2.7° .. 6.5°
        let rot = sign * rotMag
        let pressureAngle = h2 * Float.pi * 2.0
        let padJitter = h3
        let baseRadius: Float = (stageRectPt.width < 420) ? 0.255 : 0.185
        let peakWet: Float = wetnessSlider.value

        // Quick light tap starts whisper-dry (~0.16) with randomized partial dropouts; holding 1.1–1.4s compresses rubber uniformly;
        // holding even longer (~1.4s+) over-soaks and bleeds/smudges ink into the paper fibers!
        let initialTransfer: Float = held ? Self.inkTransfer(forHoldDuration: 0.0) : 0.90
        let initialWetness: Float = peakWet * Self.wetnessScale(forTransfer: initialTransfer)
        let placed = PlacedStamp(
            design: selectedDesign,
            finish: selectedFinish,
            posNorm: SIMD2(cx, cy),
            radiusNorm: baseRadius,
            rotation: rot,
            wetness: initialWetness,
            peakWetness: peakWet,
            pressProgress: 0.0,
            isHeld: held,
            holdDuration: held ? 0.0 : 1.20,
            inkTransfer: initialTransfer,
            postLiftAge: 0.0,
            ageSec: 0.0,
            seed: Float(seedCounter) * 1.6180339 + h1 * 41.0 + h3 * 17.0,
            pressure: pressureSlider.value,
            pressureAngle: pressureAngle,
            padJitter: padJitter,
            notifiedSaturation: !held
        )
        if placedStamps.count >= Self.maxGPUStamps {
            placedStamps.removeFirst()
            if let active = activeHeldStampIndex {
                activeHeldStampIndex = active > 0 ? active - 1 : nil
            }
        }
        placedStamps.append(placed)
        activeHeldStampIndex = held ? (placedStamps.count - 1) : nil
        onStampPressed?(selectedFinish)
        return true
    }

    public func releaseHeldStamp() {
        guard let idx = activeHeldStampIndex, idx < placedStamps.count else {
            activeHeldStampIndex = nil
            return
        }
        placedStamps[idx].isHeld = false
        placedStamps[idx].postLiftAge = 0.0
        // Lock post-lift drying curve to the actual wetness reached during this press (dry light taps stay matte-dry!)
        placedStamps[idx].peakWetness = placedStamps[idx].wetness
        let finalTransfer = placedStamps[idx].inkTransfer
        activeHeldStampIndex = nil
        onStampReleased?(finalTransfer)
    }

    public func undoLastStamp() {
        releaseHeldStamp()
        if !placedStamps.isEmpty {
            placedStamps.removeLast()
        }
    }

    public func clearPage() {
        activeHeldStampIndex = nil
        placedStamps.removeAll(keepingCapacity: true)
    }

    public func rewetAllStamps() {
        let targetWet = max(0.88, wetnessSlider.value)
        for i in 0..<placedStamps.count {
            placedStamps[i].wetness = targetWet
            placedStamps[i].peakWetness = targetWet
            placedStamps[i].postLiftAge = 0.0
        }
    }

    /// Feeds normalized device tilt (`x, y` in `[-1, 1]`) from iOS CoreMotion gyroscope.
    public func setExternalTilt(x: Float, y: Float) {
        isExternalGyroActive = true
        targetTilt = SIMD2(max(-1.0, min(1.0, x)), max(-1.0, min(1.0, y)))
    }

    /// Updates pointer-driven tilt parallax & placement ghost reticle on macOS.
    public func updatePointer(_ pointerPt: CGPoint?) {
        guard let pt = pointerPt, stageRectPt.width > 40, stageRectPt.height > 40, stageRectPt.contains(pt) else {
            isHoveringStage = false
            return
        }
        let nx = Float((pt.x - stageRectPt.minX) / stageRectPt.width)
        let ny = Float((pt.y - stageRectPt.minY) / stageRectPt.height)
        hoverPosNorm = SIMD2(nx, ny)
        isHoveringStage = true
        if !isExternalGyroActive {
            targetTilt = SIMD2((nx - 0.5) * 0.70, (ny - 0.5) * 0.62)
        }
    }

    /// Ease-out hold duration → ink transfer curve:
    /// - Instant/tiny light tap (`0.00–0.08s`): `0.16–0.25` (dry, patchy, incomplete transfer)
    /// - Medium press (`0.40–0.75s`): `0.54–0.72` (organic textured transfer)
    /// - Full firm hold (`1.10–1.45s`): `0.84–0.90+` (rich, crisp saturated impression)
    /// - Over-hold (`> 1.38s`): ink over-soaks, wicks outward, and slightly smudges fine details (`overleakAmount`)
    public static func inkTransfer(forHoldDuration sec: Float) -> Float {
        let clamped = max(0.0, sec)
        return 0.16 + 0.84 * (1.0 - expf(-clamped * 1.48))
    }

    /// Over-press ink overleak / smudge intensity `[0.0...1.0]` when held past the sweet spot (`> 1.38s`).
    public static func overleakAmount(forHoldDuration sec: Float) -> Float {
        let t = max(0.0, min(1.0, (sec - 1.38) / 1.15))
        return t * t * (3.0 - 2.0 * t)
    }

    /// Maps ink transfer `[0.16...1.0]` to surface wetness fraction `[0.06...1.0]` so quick dry taps
    /// look authentically matte/dry while full holds glisten with pooled wet ink.
    public static func wetnessScale(forTransfer transfer: Float) -> Float {
        let t = max(0.0, min(1.0, (transfer - 0.22) / 0.62))
        let smooth = t * t * (3.0 - 2.0 * t)
        return 0.06 + 0.94 * smooth
    }

    // MARK: - 120 Hz Overdamped Impact, Hold-Soak & Post-Lift Drying Step

    public func step(dt rawDt: Float, reduceMotion: Bool = false) -> Bool {
        let dt = min(max(rawDt, 0.0005), 1.0 / 20.0)
        var animating = controlState.step(dt: dt, reduceMotion: reduceMotion)

        for i in 0..<placedStamps.count {
            placedStamps[i].ageSec += dt

            // 1. Decisive, overdamped slam-in (no rubbery spring overshoot!)
            if placedStamps[i].pressProgress < 0.999 {
                if reduceMotion {
                    placedStamps[i].pressProgress = 1.0
                } else {
                    // Exponential overdamped curve: reaches 95% in ~82ms, decisive wood-on-paper impact!
                    placedStamps[i].pressProgress = 1.0 - expf(-placedStamps[i].ageSec * 36.0)
                    if placedStamps[i].pressProgress > 0.998 {
                        placedStamps[i].pressProgress = 1.0
                    } else {
                        animating = true
                    }
                }
            }

            // 2. Active press-and-hold → smooth ease-out ink saturation (~1.15s sweet spot) + over-hold bleed (>1.38s)
            if placedStamps[i].isHeld {
                placedStamps[i].holdDuration += dt
                let transfer = Self.inkTransfer(forHoldDuration: placedStamps[i].holdDuration)
                let overleak = Self.overleakAmount(forHoldDuration: placedStamps[i].holdDuration)
                placedStamps[i].inkTransfer = transfer
                placedStamps[i].wetness = min(1.0, placedStamps[i].peakWetness * Self.wetnessScale(forTransfer: transfer) + overleak * 0.18)
                if !placedStamps[i].notifiedSaturation && placedStamps[i].holdDuration >= 1.15 {
                    placedStamps[i].notifiedSaturation = true
                    onStampSaturated?()
                }
                animating = true
            } else {
                // 3. Post-lift glossy-to-matte drying settle (over-soaked stamps puddle more ink and dry slower!)
                placedStamps[i].postLiftAge += dt
                if placedStamps[i].wetness > 0.015 {
                    let overleak = Self.overleakAmount(forHoldDuration: placedStamps[i].holdDuration)
                    let dryRate: Float = 1.15 - 0.42 * overleak
                    // Subtle residual dampness only if user explicitly pins Ink Wetness slider near 1.0
                    let floorWet = max(0.0, (wetnessSlider.value - 0.92) * 2.5)
                    let targetW = max(floorWet, placedStamps[i].peakWetness * expf(-placedStamps[i].postLiftAge * dryRate))
                    if abs(placedStamps[i].wetness - targetW) > 0.002 || placedStamps[i].postLiftAge < 2.2 {
                        placedStamps[i].wetness = reduceMotion ? floorWet : targetW
                        if !reduceMotion { animating = true }
                    } else {
                        placedStamps[i].wetness = floorWet
                    }
                } else if placedStamps[i].postLiftAge < 1.2 && !reduceMotion {
                    animating = true
                }
            }
        }

        // 4. Smooth tilt interpolation (gyro or gentle cursor parallax + optional subtle auto-shimmer)
        let hasFoilOrWet = placedStamps.contains { $0.finish.isFoil || $0.wetness > 0.05 }
        if autoShimmer && !isExternalGyroActive && !isHoveringStage && !reduceMotion && hasFoilOrWet {
            elapsedTime += dt
            targetTilt = SIMD2(
                sinf(elapsedTime * 1.15) * 0.62,
                cosf(elapsedTime * 0.82) * 0.44
            )
            animating = true
        } else if hasFoilOrWet && !reduceMotion {
            elapsedTime += dt * 0.25
        }

        let lerpRate = min(1.0, dt * (isExternalGyroActive ? 11.0 : 5.5))
        let diff = targetTilt - currentTilt
        if length(diff) > 0.0018 {
            currentTilt += diff * lerpRate
            animating = true
        } else {
            currentTilt = targetTilt
        }

        return animating
    }

    // MARK: - Pure-ZeroKitCore Layout & UI Drawing

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        hoveredID: String? = nil,
        focusedID: String? = nil,
        pointerPt: CGPoint? = nil
    ) {
        sliderTracks.removeAll(keepingCapacity: true)
        let pal = ctx.palette
        let isCompact = boundsPt.width < 620
        let inspectorRect: CGRect

        if isCompact {
            let gapY: CGFloat = 8
            // Fit compact inspector tightly to its 4 control rows (~184pt) so the stamp canvas fills all remaining height with zero dead space!
            let inspectorH = min(184, max(158, boundsPt.height * 0.36))
            let stageH = max(170, boundsPt.height - inspectorH - gapY)
            stageRectPt = CGRect(x: boundsPt.minX, y: boundsPt.minY, width: max(200, boundsPt.width), height: stageH)
            inspectorRect = CGRect(
                x: boundsPt.minX,
                y: stageRectPt.maxY + gapY,
                width: max(200, boundsPt.width),
                height: max(144, boundsPt.maxY - stageRectPt.maxY - gapY)
            )
        } else {
            let inspectorW = min(312, max(258, boundsPt.width * 0.35))
            let gapX: CGFloat = 12
            stageRectPt = CGRect(
                x: boundsPt.minX,
                y: boundsPt.minY,
                width: max(260, boundsPt.width - inspectorW - gapX),
                height: max(240, boundsPt.height)
            )
            inspectorRect = CGRect(
                x: stageRectPt.maxX + gapX,
                y: boundsPt.minY,
                width: inspectorW,
                height: max(240, boundsPt.height)
            )
        }
        stageCornerRadiusPt = ctx.themeRadius(16)
        updatePointer(pointerPt)

        // 1. Stage Card Frame & Hit Region (Metal ShaderEffect paints the substrate + wet ink + foil inside `preGlass`)
        let fallbackBg: SIMD4<Float>
        switch paperStock {
        case .ticketGuilloche: fallbackBg = SIMD4(0.95, 0.93, 0.88, 1.0)
        case .obsidianCard: fallbackBg = SIMD4(0.08, 0.09, 0.13, 1.0)
        case .photoMemory: fallbackBg = SIMD4(0.11, 0.13, 0.18, 1.0)
        }
        ctx.addSoftShadow(stageRectPt, radiusPt: stageCornerRadiusPt, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, pal.isLight ? 0.12 : 0.34), layer: .cards)
        ctx.addRect(stageRectPt, radiusPt: stageCornerRadiusPt, fill: fallbackBg, border: pal.border, borderWidthPt: 0.75, layer: .cards)
        ctx.registerHit(HitRegion(
            id: "stamp_stage_canvas",
            rectPt: stageRectPt,
            clipRectPt: stageRectPt,
            zOrder: 10,
            role: .button,
            label: "Stamp Canvas — Tap for vintage dry press, hold to soak ink",
            cursor: .pointingHand
        ))

        // 2. Floating Liquid Glass Stage HUD pills on `.glassChrome` (refracts the ticket/photo/foil underneath!)
        drawStageHUD(into: ctx, stageRect: stageRectPt, isCompact: isCompact)

        // 3. Inspector / Stamp Control Palette
        if isCompact {
            drawCompactInspector(into: ctx, rect: inspectorRect, hoveredID: hoveredID, focusedID: focusedID)
        } else {
            drawDesktopInspector(into: ctx, rect: inspectorRect, hoveredID: hoveredID, focusedID: focusedID)
        }
    }

    private func drawStageHUD(into ctx: RenderContext, stageRect: CGRect, isCompact: Bool) {
        let onDark = (paperStock != .ticketGuilloche)
        let pillTint = onDark ? SIMD4<Float>(0.09, 0.10, 0.15, 0.62) : SIMD4<Float>(1.0, 0.99, 0.96, 0.62)
        let pillInk = onDark ? SIMD4<Float>(0.95, 0.96, 0.99, 0.95) : SIMD4<Float>(0.15, 0.14, 0.13, 0.92)
        let pillMuted = onDark ? SIMD4<Float>(0.76, 0.80, 0.88, 0.88) : SIMD4<Float>(0.36, 0.34, 0.31, 0.84)
        let pillBorder = onDark ? SIMD4<Float>(1, 1, 1, 0.18) : SIMD4<Float>(0, 0, 0, 0.10)

        let titleBadge: String
        if let idx = activeHeldStampIndex, idx < placedStamps.count {
            let pct = Int(round(placedStamps[idx].inkTransfer * 100))
            titleBadge = "Pressing · Ink Transfer \(pct)%"
        } else if paperStock == .photoMemory {
            titleBadge = "\(selectedDesign.title) · Die-Cut Sticker"
        } else if selectedFinish.isFoil {
            titleBadge = "\(selectedDesign.title) · Metallic \(selectedFinish.title) Ink"
        } else {
            titleBadge = "\(selectedDesign.title) · Wet \(selectedFinish.title) Ink"
        }
        let bw = min(stageRect.width - 24, CGFloat(ctx.measureWidth(titleBadge, role: .semibold, sizePt: isCompact ? 10 : 11)) + 22)
        let topPill = CGRect(x: stageRect.minX + 12, y: stageRect.minY + 10, width: bw, height: isCompact ? 22 : 26)
        ctx.addLiquidGlass(topPill, radiusPt: Float(topPill.height * 0.5), tint: pillTint, border: pillBorder, borderWidthPt: 0.7, clipPt: stageRect, layer: .glassChrome)
        ctx.drawText(titleBadge, xPt: Float(topPill.minX + 11), yPt: Float(topPill.minY + (isCompact ? 4.5 : 6)), role: .semibold, sizePt: isCompact ? 10 : 11, color: pillInk, maxWidthPt: topPill.width - 18, clipPt: topPill, layer: .glassChrome)

        let hint: String
        if isExternalGyroActive {
            if let lbl = externalTiltLabel {
                hint = "Tap light for dry ink · Hold to soak · Tilt screen (\(lbl))"
            } else {
                hint = String(format: "Tap dry · Hold to soak · Gyro %.2f, %.2f", currentTilt.x, currentTilt.y)
            }
        } else if isCompact {
            hint = "Tap dry · Hold to soak · Over-hold bleeds · Tilt for sheen"
        } else {
            hint = "Tap dry · Hold to soak · Over-hold bleeds · Move cursor for sheen"
        }
        let hw = min(stageRect.width - 24, CGFloat(ctx.measureWidth(hint, role: .medium, sizePt: isCompact ? 9.5 : 10.5)) + 20)
        if stageRect.height > 150 && hw > 60 {
            let botPill = CGRect(x: stageRect.maxX - hw - 12, y: stageRect.maxY - (isCompact ? 28 : 34), width: hw, height: isCompact ? 20 : 24)
            ctx.addLiquidGlass(botPill, radiusPt: Float(botPill.height * 0.5), tint: pillTint, border: pillBorder, borderWidthPt: 0.65, clipPt: stageRect, layer: .glassChrome)
            ctx.drawText(hint, xPt: Float(botPill.minX + 10), yPt: Float(botPill.minY + (isCompact ? 4 : 5.5)), role: .medium, sizePt: isCompact ? 9.5 : 10.5, color: pillMuted, maxWidthPt: botPill.width - 16, clipPt: botPill, layer: .glassChrome)
        }
    }

    private func drawDesktopInspector(into ctx: RenderContext, rect: CGRect, hoveredID: String?, focusedID: String?) {
        let pal = ctx.palette
        let cardR = ctx.themeRadius(16)
        ctx.addRect(rect, radiusPt: cardR, fill: pal.surface, border: pal.border, borderWidthPt: 0.75, layer: .cards)

        let ix = rect.minX + 14
        let iw = max(140, rect.width - 28)
        var cy = rect.minY + 14

        ctx.drawText("Wet & Metallic Ink Studio", xPt: Float(ix), yPt: Float(cy), role: .semibold, sizePt: 14, color: pal.textPrimary, maxWidthPt: iw, clipPt: rect, layer: .cards, applyTextScale: true)
        cy += 20
        ctx.drawText("Light tap = dry stamp · Hold = soaked · Tilt = sheen", xPt: Float(ix), yPt: Float(cy), role: .regular, sizePt: 10.5, color: pal.textSecondary, maxWidthPt: iw, clipPt: rect, layer: .cards, applyTextScale: true)
        cy += 22

        // Section 1: Apple-Inspired Stamps (2x3 grid)
        ctx.drawText("STAMPS", xPt: Float(ix), yPt: Float(cy), role: .semibold, sizePt: 9.5, color: pal.textMuted, maxWidthPt: iw, clipPt: rect, layer: .cards)
        cy += 15
        let sCols = 2
        let sGap: CGFloat = 6
        let sW = (iw - sGap) * 0.5
        let sH: CGFloat = 28
        for (idx, design) in StampDesign.allCases.enumerated() {
            let col = idx % sCols
            let row = idx / sCols
            let r = CGRect(x: ix + CGFloat(col) * (sW + sGap), y: cy + CGFloat(row) * (sH + sGap), width: sW, height: sH)
            let id = "stamp_design_\(design.rawValue)"
            let isSel = selectedDesign == design
            let isHov = hoveredID == id
            let fill = isSel ? pal.accent : (isHov ? pal.surfaceElevated : pal.surfaceSubtle)
            let ink = isSel ? Theme.filledForeground(on: pal.accent, increaseContrast: ctx.increaseContrast) : pal.textPrimary
            ctx.addRect(r, radiusPt: ctx.themeRadius(8), fill: fill, border: isSel ? .zero : pal.border, borderWidthPt: 0.6, clipPt: rect, layer: .cards)
            ctx.drawSymbol(design.symbol, centerXPt: Float(r.minX + 15), centerYPt: Float(r.midY), pointSize: 11, role: isSel ? .semibold : .medium, color: ink, clipPt: r, layer: .cards)
            ctx.drawText(design.title, xPt: Float(r.minX + 27), yPt: Float(r.minY + 7), role: isSel ? .semibold : .medium, sizePt: 11, color: ink, maxWidthPt: r.width - 32, clipPt: r, layer: .cards)
            ctx.registerHit(HitRegion(id: id, rectPt: r, clipRectPt: rect, zOrder: 40, role: .radioButton, label: design.title, groupID: "stamp_designs", isSelected: isSel, isFocused: focusedID == id, cursor: .pointingHand, focusGroupID: "stamp_designs"))
        }
        cy += CGFloat((StampDesign.allCases.count + 1) / 2) * (sH + sGap) + 8

        // Section 2: Wet Inks (6 swatches)
        ctx.drawText("WET INKS", xPt: Float(ix), yPt: Float(cy), role: .semibold, sizePt: 9.5, color: pal.textMuted, maxWidthPt: iw, clipPt: rect, layer: .cards)
        cy += 15
        let inkCount = StampFinish.wetInks.count
        let inkGap: CGFloat = 6
        let inkW = (iw - inkGap * CGFloat(inkCount - 1)) / CGFloat(inkCount)
        let inkH: CGFloat = 28
        for (i, finish) in StampFinish.wetInks.enumerated() {
            let r = CGRect(x: ix + CGFloat(i) * (inkW + inkGap), y: cy, width: inkW, height: inkH)
            let id = "stamp_finish_\(finish.rawValue)"
            let isSel = selectedFinish == finish
            let isHov = hoveredID == id
            let borderCol = isSel ? pal.textPrimary : (isHov ? pal.borderStrong : pal.border)
            ctx.addRect(r, radiusPt: 9, fill: finish.swatchRGBA, border: borderCol, borderWidthPt: isSel ? 2.0 : 0.75, clipPt: rect, layer: .cards)
            if isSel {
                let dot = CGRect(x: r.midX - 3, y: r.midY - 3, width: 6, height: 6)
                ctx.addRect(dot, radiusPt: 3, fill: SIMD4(1, 1, 1, 0.95), clipPt: r, layer: .cards)
            }
            ctx.registerHit(HitRegion(id: id, rectPt: r, clipRectPt: rect, zOrder: 40, role: .radioButton, label: "\(finish.title) Wet Ink", groupID: "stamp_finishes", isSelected: isSel, isFocused: focusedID == id, cursor: .pointingHand, focusGroupID: "stamp_finishes"))
        }
        cy += inkH + 10

        // Section 3: Metallic & Shimmer Inks (2x2)
        ctx.drawText("METALLIC INKS", xPt: Float(ix), yPt: Float(cy), role: .semibold, sizePt: 9.5, color: pal.textMuted, maxWidthPt: iw, clipPt: rect, layer: .cards)
        cy += 15
        let foilCols = 2
        let foilW = (iw - sGap) * 0.5
        let foilH: CGFloat = 28
        for (idx, finish) in StampFinish.metallicFoils.enumerated() {
            let col = idx % foilCols
            let row = idx / foilCols
            let r = CGRect(x: ix + CGFloat(col) * (foilW + sGap), y: cy + CGFloat(row) * (foilH + sGap), width: foilW, height: foilH)
            let id = "stamp_finish_\(finish.rawValue)"
            let isSel = selectedFinish == finish
            let isHov = hoveredID == id
            let fill = (isSel || isHov) ? pal.surfaceElevated : pal.surfaceSubtle
            let borderCol = isSel ? pal.accent : pal.border
            ctx.addRect(r, radiusPt: ctx.themeRadius(8), fill: fill, border: borderCol, borderWidthPt: isSel ? 1.5 : 0.65, clipPt: rect, layer: .cards)
            let swatch = CGRect(x: r.minX + 6, y: r.midY - 8, width: 16, height: 16)
            ctx.addRect(swatch, radiusPt: 8, fill: finish.swatchRGBA, fillBottom: finish.swatchSecondaryRGBA, border: SIMD4(1, 1, 1, 0.35), borderWidthPt: 0.6, clipPt: r, layer: .cards)
            ctx.drawText(finish.title, xPt: Float(swatch.maxX + 6), yPt: Float(r.minY + 7), role: isSel ? .semibold : .medium, sizePt: 10.5, color: pal.textPrimary, maxWidthPt: r.width - 30, clipPt: r, layer: .cards)
            ctx.registerHit(HitRegion(id: id, rectPt: r, clipRectPt: rect, zOrder: 40, role: .radioButton, label: "\(finish.title) Metallic Ink", groupID: "stamp_finishes", isSelected: isSel, isFocused: focusedID == id, cursor: .pointingHand, focusGroupID: "stamp_finishes"))
        }
        cy += 2 * (foilH + sGap) + 8

        // Section 4: Sliders
        let sliderSpecs: [(SliderBehavior, String, String)] = [
            (wetnessSlider, "Ink Wetness", String(format: "%.0f%%", wetnessSlider.value * 100)),
            (pressureSlider, "Rubber Pressure", String(format: "%.0f%%", pressureSlider.value * 100)),
            (shimmerSlider, "Metallic Sheen", String(format: "%.0f%%", shimmerSlider.value * 100))
        ]
        for (beh, label, val) in sliderSpecs {
            guard cy + 36 <= rect.maxY - 78 else { break }
            let sr = CGRect(x: ix, y: cy, width: iw, height: 38)
            let trackR = SliderAtom.draw(
                into: ctx,
                behavior: beh,
                label: label,
                rectPt: sr,
                valueText: val,
                state: controlState,
                isFocused: focusedID == beh.id,
                clipPt: rect,
                layer: .cards,
                zOrder: 40
            )
            sliderTracks[beh.id] = trackR
            cy += 42
        }

        // Section 5: Substrate (Ticket / Obsidian / Photo) & Tilt + Utility Row
        let bottomRowH: CGFloat = 28
        let row2Y = max(cy + 4, rect.maxY - bottomRowH - 12)
        let row1Y = row2Y - bottomRowH - 6
        if row1Y >= cy {
            let halfW = (iw - 6) * 0.5
            let paperR = CGRect(x: ix, y: row1Y, width: halfW, height: bottomRowH)
            let paperSym: String
            switch paperStock {
            case .ticketGuilloche: paperSym = "ticket"
            case .obsidianCard: paperSym = "moon.stars.fill"
            case .photoMemory: paperSym = "photo.fill"
            }
            drawActionPill(into: ctx, id: "stamp_toggle_paper", rect: paperR, title: "Surface: \(paperStock.title)", symbol: paperSym, active: paperStock != .ticketGuilloche, hovered: hoveredID == "stamp_toggle_paper", focused: focusedID == "stamp_toggle_paper", clipPt: rect)

            let tiltR = CGRect(x: paperR.maxX + 6, y: row1Y, width: halfW, height: bottomRowH)
            let tiltLabel = isExternalGyroActive ? (externalTiltLabel ?? "Gyro: Live") : (autoShimmer ? "Tilt: Auto" : "Tilt: Cursor")
            drawActionPill(into: ctx, id: "stamp_toggle_shimmer", rect: tiltR, title: tiltLabel, symbol: "gyroscope", active: autoShimmer || isExternalGyroActive, hovered: hoveredID == "stamp_toggle_shimmer", focused: focusedID == "stamp_toggle_shimmer", clipPt: rect)
        }

        let thirdW = (iw - 12) / 3.0
        let rewetR = CGRect(x: ix, y: row2Y, width: thirdW, height: bottomRowH)
        let undoR = CGRect(x: rewetR.maxX + 6, y: row2Y, width: thirdW, height: bottomRowH)
        let clearR = CGRect(x: undoR.maxX + 6, y: row2Y, width: thirdW, height: bottomRowH)
        drawActionPill(into: ctx, id: "stamp_rewet", rect: rewetR, title: "Re-Wet", symbol: "drop.halffull", active: false, hovered: hoveredID == "stamp_rewet", focused: focusedID == "stamp_rewet", clipPt: rect)
        drawActionPill(into: ctx, id: "stamp_undo", rect: undoR, title: "Undo", symbol: "arrow.uturn.backward", active: false, hovered: hoveredID == "stamp_undo", focused: focusedID == "stamp_undo", clipPt: rect)
        drawActionPill(into: ctx, id: "stamp_clear", rect: clearR, title: "Clear", symbol: "trash", active: false, hovered: hoveredID == "stamp_clear", focused: focusedID == "stamp_clear", clipPt: rect)
    }

    private func drawCompactInspector(into ctx: RenderContext, rect: CGRect, hoveredID: String?, focusedID: String?) {
        let pal = ctx.palette
        ctx.addRect(rect, radiusPt: ctx.themeRadius(14), fill: pal.surface, border: pal.border, borderWidthPt: 0.75, layer: .cards)
        let ix = rect.minX + 10
        let iw = max(120, rect.width - 20)
        let tight = rect.height < 176
        let padY: CGFloat = tight ? 8 : 10
        let gap: CGFloat = 5
        var cy = rect.minY + padY

        // Row 1: 6 Stamp Designs (3x2)
        let cols = 3
        let btnW = (iw - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let btnH: CGFloat = tight ? 25 : 28
        for (idx, design) in StampDesign.allCases.enumerated() {
            let col = idx % cols
            let row = idx / cols
            let r = CGRect(x: ix + CGFloat(col) * (btnW + gap), y: cy + CGFloat(row) * (btnH + gap), width: btnW, height: btnH)
            let id = "stamp_design_\(design.rawValue)"
            let isSel = selectedDesign == design
            let fill = isSel ? pal.accent : pal.surfaceSubtle
            let ink = isSel ? Theme.filledForeground(on: pal.accent, increaseContrast: ctx.increaseContrast) : pal.textPrimary
            ctx.addRect(r, radiusPt: 8, fill: fill, border: isSel ? .zero : pal.border, borderWidthPt: 0.6, clipPt: rect, layer: .cards)
            let tw = min(r.width - 8, ctx.measureWidth(design.title, role: isSel ? .semibold : .medium, sizePt: 10.5))
            ctx.drawText(design.title, xPt: Float(max(r.minX + 4, r.midX - tw * 0.5)), yPt: Float(r.midY - 6.5), role: isSel ? .semibold : .medium, sizePt: 10.5, color: ink, maxWidthPt: r.width - 8, clipPt: r, layer: .cards)
            ctx.registerHit(HitRegion(id: id, rectPt: r, clipRectPt: rect, zOrder: 40, role: .radioButton, label: design.title, groupID: "stamp_designs", isSelected: isSel, isFocused: focusedID == id, cursor: .pointingHand))
        }
        cy += 2 * btnH + gap + (tight ? 5 : 6)

        // Row 2: 6 Wet Ink Swatches
        let inkCount = StampFinish.wetInks.count
        let inkW = (iw - gap * CGFloat(inkCount - 1)) / CGFloat(inkCount)
        let inkH: CGFloat = tight ? 23 : 26
        for (i, finish) in StampFinish.wetInks.enumerated() {
            let r = CGRect(x: ix + CGFloat(i) * (inkW + gap), y: cy, width: inkW, height: inkH)
            let id = "stamp_finish_\(finish.rawValue)"
            let isSel = selectedFinish == finish
            ctx.addRect(r, radiusPt: 8, fill: finish.swatchRGBA, border: isSel ? pal.textPrimary : pal.border, borderWidthPt: isSel ? 2.0 : 0.7, clipPt: rect, layer: .cards)
            if isSel {
                ctx.addRect(CGRect(x: r.midX - 3, y: r.midY - 3, width: 6, height: 6), radiusPt: 3, fill: SIMD4(1, 1, 1, 0.95), clipPt: r, layer: .cards)
            }
            ctx.registerHit(HitRegion(id: id, rectPt: r, clipRectPt: rect, zOrder: 40, role: .radioButton, label: finish.title, groupID: "stamp_finishes", isSelected: isSel, cursor: .pointingHand))
        }
        cy += inkH + (tight ? 5 : 6)

        // Row 3: 4 Gyro Foils
        let foilCount = StampFinish.metallicFoils.count
        let foilW = (iw - gap * CGFloat(foilCount - 1)) / CGFloat(foilCount)
        let foilH: CGFloat = tight ? 25 : 28
        for (i, finish) in StampFinish.metallicFoils.enumerated() {
            let r = CGRect(x: ix + CGFloat(i) * (foilW + gap), y: cy, width: foilW, height: foilH)
            let id = "stamp_finish_\(finish.rawValue)"
            let isSel = selectedFinish == finish
            ctx.addRect(r, radiusPt: 8, fill: isSel ? pal.surfaceElevated : pal.surfaceSubtle, border: isSel ? pal.accent : pal.border, borderWidthPt: isSel ? 1.5 : 0.65, clipPt: rect, layer: .cards)
            let dot = CGRect(x: r.minX + 5, y: r.midY - 5.5, width: 11, height: 11)
            ctx.addRect(dot, radiusPt: 5.5, fill: finish.swatchRGBA, fillBottom: finish.swatchSecondaryRGBA, clipPt: r, layer: .cards)
            ctx.drawText(finish.shortTitle, xPt: Float(dot.maxX + 4), yPt: Float(r.midY - 6.0), role: isSel ? .semibold : .medium, sizePt: 10, color: pal.textPrimary, maxWidthPt: r.width - 22, clipPt: r, layer: .cards)
            ctx.registerHit(HitRegion(id: id, rectPt: r, clipRectPt: rect, zOrder: 40, role: .radioButton, label: "\(finish.title) Foil", groupID: "stamp_finishes", isSelected: isSel, cursor: .pointingHand))
        }
        cy += foilH + (tight ? 5 : 6)

        // Row 4: Surface (Ticket / Obsidian / Photo) / Re-Wet / Undo / Clear
        let actH: CGFloat = tight ? 25 : 28
        if cy + actH <= rect.maxY - 4 {
            let actW = (iw - gap * 3) * 0.25
            let actions: [(String, String, String, Bool)] = [
                ("stamp_toggle_paper", paperStock.title, "ticket", paperStock != .ticketGuilloche),
                ("stamp_rewet", "Re-Wet", "drop.halffull", false),
                ("stamp_undo", "Undo", "arrow.uturn.backward", false),
                ("stamp_clear", "Clear", "trash", false)
            ]
            for (i, act) in actions.enumerated() {
                let r = CGRect(x: ix + CGFloat(i) * (actW + gap), y: cy, width: actW, height: actH)
                drawActionPill(into: ctx, id: act.0, rect: r, title: act.1, symbol: act.2, active: act.3, hovered: hoveredID == act.0, focused: focusedID == act.0, clipPt: rect, compact: true)
            }
        }
    }

    private func drawActionPill(
        into ctx: RenderContext,
        id: String,
        rect: CGRect,
        title: String,
        symbol: String,
        active: Bool,
        hovered: Bool,
        focused: Bool,
        clipPt: CGRect,
        compact: Bool = false
    ) {
        let pal = ctx.palette
        let fill = active ? pal.accent : (hovered ? pal.surfaceElevated : pal.surfaceSubtle)
        let ink = active ? Theme.filledForeground(on: pal.accent, increaseContrast: ctx.increaseContrast) : pal.textPrimary
        ctx.addRect(rect, radiusPt: ctx.themeRadius(8), fill: fill, border: active ? .zero : pal.border, borderWidthPt: 0.65, clipPt: clipPt, layer: .cards)
        if compact {
            let tw = min(rect.width - 6, ctx.measureWidth(title, role: .medium, sizePt: 10))
            ctx.drawText(title, xPt: Float(max(rect.minX + 3, rect.midX - tw * 0.5)), yPt: Float(rect.minY + 6.5), role: .medium, sizePt: 10, color: ink, maxWidthPt: rect.width - 6, clipPt: rect, layer: .cards)
        } else {
            let fontSz: CGFloat = 10.5
            let tw = ctx.measureWidth(title, role: .medium, sizePt: fontSz)
            let totalW = min(rect.width - 10, 14 + CGFloat(tw))
            let startX = rect.midX - totalW * 0.5
            ctx.drawSymbol(symbol, centerXPt: Float(startX + 5.5), centerYPt: Float(rect.midY), pointSize: 10, role: .medium, color: ink, clipPt: rect, layer: .cards)
            ctx.drawText(title, xPt: Float(startX + 14), yPt: Float(rect.minY + 7), role: .medium, sizePt: fontSz, color: ink, maxWidthPt: max(10, rect.maxX - startX - 16), clipPt: rect, layer: .cards)
        }
        ctx.registerHit(HitRegion(id: id, rectPt: rect, clipRectPt: clipPt, zOrder: 40, role: .button, label: title, isSelected: active, isFocused: focused, cursor: .pointingHand))
    }

    // MARK: - Interaction Handling

    @discardableResult
    public func handleAction(id: String) -> Bool {
        if id.hasPrefix("stamp_design_"), let raw = Int(id.dropFirst("stamp_design_".count)), let d = StampDesign(rawValue: raw) {
            selectedDesign = d
            return true
        }
        if id.hasPrefix("stamp_finish_"), let raw = Int(id.dropFirst("stamp_finish_".count)), let f = StampFinish(rawValue: raw) {
            selectedFinish = f
            return true
        }
        switch id {
        case "stamp_toggle_paper":
            paperStock = paperStock.next
            return true
        case "stamp_toggle_shimmer":
            if let handler = onToggleTiltMode {
                handler()
            } else {
                autoShimmer.toggle()
            }
            return true
        case "stamp_rewet":
            rewetAllStamps()
            return true
        case "stamp_undo":
            undoLastStamp()
            return true
        case "stamp_clear":
            clearPage()
            return true
        default:
            return false
        }
    }

    @discardableResult
    public func handlePointerDown(at pt: CGPoint) -> Bool {
        if let r = sliderTracks[wetnessSlider.id], wetnessSlider.handlePointerDown(at: pt, trackRect: r) { return true }
        if let r = sliderTracks[pressureSlider.id], pressureSlider.handlePointerDown(at: pt, trackRect: r) { return true }
        if let r = sliderTracks[shimmerSlider.id], shimmerSlider.handlePointerDown(at: pt, trackRect: r) { return true }
        if stageRectPt.contains(pt) {
            return stamp(at: pt)
        }
        return false
    }

    @discardableResult
    public func handlePointerDragged(to pt: CGPoint) -> Bool {
        if wetnessSlider.isDragging, let r = sliderTracks[wetnessSlider.id] { return wetnessSlider.handlePointerDrag(to: pt, trackRect: r) }
        if pressureSlider.isDragging, let r = sliderTracks[pressureSlider.id] { return pressureSlider.handlePointerDrag(to: pt, trackRect: r) }
        if shimmerSlider.isDragging, let r = sliderTracks[shimmerSlider.id] { return shimmerSlider.handlePointerDrag(to: pt, trackRect: r) }
        if stageRectPt.contains(pt) {
            updatePointer(pt)
            return true
        }
        return false
    }

    /// `cancelled` rolls sliders back; a stamp already pressed onto the page always lifts normally.
    public func handlePointerUp(cancelled: Bool = false) {
        wetnessSlider.handlePointerUp(cancelled: cancelled)
        pressureSlider.handlePointerUp(cancelled: cancelled)
        shimmerSlider.handlePointerUp(cancelled: cancelled)
        releaseHeldStamp()
    }

    @discardableResult
    public func handleSliderStep(actionID: String, delta: Int) -> Bool {
        let d = max(-10, min(10, delta))
        switch actionID {
        case wetnessSlider.id: return wetnessSlider.stepBy(d)
        case pressureSlider.id: return pressureSlider.stepBy(d)
        case shimmerSlider.id: return shimmerSlider.stepBy(d)
        default: return false
        }
    }

    /// Rolls back the live slider drag, if any; the eventual pointer-up then commits nothing.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        guard wetnessSlider.isDragging || pressureSlider.isDragging || shimmerSlider.isDragging else { return false }
        handlePointerUp(cancelled: true)
        return true
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, focusedID: String?) -> Bool {
        if event.keyCode == 53, cancelLiveDrag() { return true }
        if event.modifiers.contains(.command), event.charactersIgnoringModifiers.lowercased() == "z" {
            undoLastStamp()
            return true
        }
        guard let fid = focusedID else { return false }
        switch fid {
        case wetnessSlider.id: return wetnessSlider.handleKeyDown(event, isFocused: true)
        case pressureSlider.id: return pressureSlider.handleKeyDown(event, isFocused: true)
        case shimmerSlider.id: return shimmerSlider.handleKeyDown(event, isFocused: true)
        default: return false
        }
    }

    // MARK: - Metal ShaderEffect Pipeline & Offscreen Oracle

    public func isReady(for device: MTLDevice?) -> Bool {
        guard let dev = device, cachedDeviceID == dev.registryID else { return false }
        return shaderEffect != nil && atlasTexture != nil && fallbackPhotoTexture != nil
    }

    @discardableResult
    public func warmUp(device: MTLDevice) -> Bool {
        if cachedDeviceID == device.registryID, shaderEffect != nil, atlasTexture != nil, fallbackPhotoTexture != nil {
            return true
        }
        cachedDeviceID = device.registryID
        shaderEffect = nil
        atlasTexture = nil
        fallbackPhotoTexture = nil

        do {
            let effect = try ShaderEffect(
                device: device,
                mslSource: Self.stampShaderMSL,
                fragmentFunction: "stampStudioFragment",
                blendMode: .alpha
            )
            guard let atlas = Self.buildStampAtlasTexture(device: device),
                  let fallback = Self.makeFallbackPhotoTexture(device: device) else {
                return false
            }
            self.shaderEffect = effect
            self.atlasTexture = atlas
            self.fallbackPhotoTexture = fallback
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    public func encode(into pass: CompositorPassContext) -> Int {
        guard stageRectPt.width > 20, stageRectPt.height > 20 else { return 0 }
        guard warmUp(device: pass.commandBuffer.device),
              let effect = shaderEffect,
              let atlas = atlasTexture,
              let fallback = fallbackPhotoTexture else {
            return 0
        }
        let photoTex = photoTexture ?? fallback
        let hasPhoto: Float = (photoTexture != nil) ? 1.0 : 0.0
        let photoAspect: Float = (photoTexture != nil && photoTex.height > 0)
            ? Float(photoTex.width) / Float(photoTex.height)
            : 1.5
        let uniforms = makeUniforms(
            stageSizePt: SIMD2(Float(stageRectPt.width), Float(stageRectPt.height)),
            photoAspect: photoAspect,
            hasPhotoTex: hasPhoto
        )
        return effect.encode(
            into: pass,
            rectPt: stageRectPt,
            uniforms: uniforms,
            textures: [atlas, photoTex]
        )
    }

    /// Deterministic offscreen `.rgba32Float` GPU render for pixel-oracle unit tests.
    public func renderOffscreenFloat32(
        device: MTLDevice,
        commandQueue: MTLCommandQueue,
        width: Int = 256,
        height: Int = 256
    ) throws -> [SIMD4<Float>] {
        guard warmUp(device: device),
              let effect = shaderEffect,
              let atlas = atlasTexture,
              let fallback = fallbackPhotoTexture else {
            throw ShaderEffectError.offscreenExecutionFailed
        }
        let photoTex = photoTexture ?? fallback
        let hasPhoto: Float = (photoTexture != nil) ? 1.0 : 0.0
        let photoAspect: Float = (photoTexture != nil && photoTex.height > 0)
            ? Float(photoTex.width) / Float(photoTex.height)
            : 1.5
        let uniforms = makeUniforms(
            stageSizePt: SIMD2(Float(width), Float(height)),
            photoAspect: photoAspect,
            hasPhotoTex: hasPhoto
        )
        return try effect.encodeOffscreenFloat32(
            commandQueue: commandQueue,
            width: width,
            height: height,
            uniforms: uniforms,
            textures: [atlas, photoTex]
        )
    }

    public func makeUniforms(
        stageSizePt: SIMD2<Float>,
        photoAspect: Float = 1.5,
        hasPhotoTex: Float = 0.0
    ) -> StampStageUniforms {
        let gpuStamps: [StampGPUInstance] = placedStamps.suffix(Self.maxGPUStamps).map { s in
            StampGPUInstance(
                posNorm: s.posNorm,
                radiusNorm: s.radiusNorm,
                rotation: s.rotation,
                colorRGBA: s.finish.swatchRGBA,
                meta0: SIMD4(
                    Float(s.design.rawValue),
                    s.wetness,
                    s.pressProgress,
                    s.finish.shaderFinishKind
                ),
                meta1: SIMD4(
                    s.seed,
                    s.inkTransfer * s.pressure,
                    shimmerSlider.value,
                    s.pressureAngle
                ),
                meta2: SIMD4(
                    s.isHeld ? 1.0 : 0.0,
                    s.postLiftAge,
                    s.holdDuration,
                    s.padJitter
                )
            )
        }
        let previewRadius: Float = (stageSizePt.x < 420) ? 0.255 : 0.185
        return StampStageUniforms(
            stageSizePt: stageSizePt,
            tilt: currentTilt,
            time: elapsedTime,
            paperMode: Float(paperStock.rawValue),
            stampCount: UInt32(gpuStamps.count),
            cornerRadiusPt: stageCornerRadiusPt,
            hoverPosNorm: hoverPosNorm,
            hoverRadiusNorm: previewRadius,
            hoverActive: (isHoveringStage && activeHeldStampIndex == nil) ? 1.0 : 0.0,
            photoAspect: photoAspect,
            hasPhotoTex: hasPhotoTex,
            stampList: gpuStamps
        )
    }

    private func hash01(_ n: UInt32) -> Float {
        var x = n &* 747796405 &+ 2891336453
        x = ((x >> ((x >> 28) &+ 4)) ^ x) &* 277803737
        x = (x >> 22) ^ x
        return Float(x & 0xFFFF) / 65535.0
    }

    // MARK: - 4-Channel (.rgba8Unorm) Crisp Stamp Atlas Builder
    // R = crisp relief mask | G = Gaussian bleed/emboss | B = eroded inner core | A = die-cut sticker silhouette

    private static func makeFallbackPhotoTexture(device: MTLDevice) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 2, height: 2, mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = device.zkCPUAccessibleTextureStorageMode
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        let px: [UInt8] = [
            36, 46, 72, 255,  48, 60, 88, 255,
            24, 30, 46, 255,  32, 42, 62, 255
        ]
        tex.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0, withBytes: px, bytesPerRow: 8)
        return tex
    }

    private static func buildStampAtlasTexture(device: MTLDevice) -> MTLTexture? {
        let tile = 512
        let cols = 3
        let rows = 2
        let atlasW = tile * cols
        let atlasH = tile * rows

        var rgbaBytes = [UInt8](repeating: 0, count: atlasW * atlasH * 4)
        let colorSpace = CGColorSpaceCreateDeviceGray()

        for design in StampDesign.allCases {
            var maskBuf = [UInt8](repeating: 0, count: tile * tile)
            var stickerBuf = [UInt8](repeating: 0, count: tile * tile)

            if let cg = CGContext(
                data: &maskBuf,
                width: tile,
                height: tile,
                bitsPerComponent: 8,
                bytesPerRow: tile,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                cg.translateBy(x: 0, y: CGFloat(tile))
                cg.scaleBy(x: 1, y: -1)
                cg.setAllowsAntialiasing(true)
                cg.setShouldAntialias(true)
                cg.setFillColor(gray: 0.0, alpha: 1.0)
                cg.fill(CGRect(x: 0, y: 0, width: tile, height: tile))
                drawStampArtwork(design, in: cg, size: CGFloat(tile))
            }

            if let cgStick = CGContext(
                data: &stickerBuf,
                width: tile,
                height: tile,
                bitsPerComponent: 8,
                bytesPerRow: tile,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                cgStick.translateBy(x: 0, y: CGFloat(tile))
                cgStick.scaleBy(x: 1, y: -1)
                cgStick.setAllowsAntialiasing(true)
                cgStick.setShouldAntialias(true)
                cgStick.setFillColor(gray: 0.0, alpha: 1.0)
                cgStick.fill(CGRect(x: 0, y: 0, width: tile, height: tile))
                drawStampStickerSilhouette(design, in: cgStick, size: CGFloat(tile))
            }

            // G = Wide Gaussian capillary bleed & juicy liquid meniscus dome field
            let bleedBuf = gaussianBlurGrayscale(maskBuf, width: tile, height: tile, radius: 14)
            // B = Deep morphological erosion (radius 7) -> `R - B` gives unmistakable, chunky analog wet-edge pooling!
            let erodedBuf = erodeGrayscale(maskBuf, width: tile, height: tile, radius: 7)

            let col = design.rawValue % cols
            let row = design.rawValue / cols
            let dstX0 = col * tile
            let dstY0 = row * tile
            for y in 0..<tile {
                let srcRow = y * tile
                let dstRow = ((dstY0 + y) * atlasW + dstX0) * 4
                for x in 0..<tile {
                    let i = srcRow + x
                    let d = dstRow + x * 4
                    rgbaBytes[d + 0] = maskBuf[i]
                    rgbaBytes[d + 1] = bleedBuf[i]
                    rgbaBytes[d + 2] = erodedBuf[i]
                    rgbaBytes[d + 3] = stickerBuf[i]
                }
            }
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: atlasW,
            height: atlasH,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        #if os(macOS)
        desc.storageMode = .managed
        #else
        desc.storageMode = .shared
        #endif
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        rgbaBytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, atlasW, atlasH),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: atlasW * 4
                )
            }
        }
        return tex
    }

    private static func gaussianBlurGrayscale(_ src: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        var cur = src.map { Float($0) / 255.0 }
        var tmp = [Float](repeating: 0, count: width * height)
        let passes = [radius, max(2, radius * 2 / 3), max(2, radius / 2)]

        for r in passes {
            let win = Float(r * 2 + 1)
            for y in 0..<height {
                let rowOff = y * width
                var acc: Float = cur[rowOff] * Float(r + 1)
                for k in 1...r { acc += cur[rowOff + min(width - 1, k)] }
                for x in 0..<width {
                    tmp[rowOff + x] = acc / win
                    let addX = min(width - 1, x + r + 1)
                    let subX = max(0, x - r)
                    acc += cur[rowOff + addX] - cur[rowOff + subX]
                }
            }
            for x in 0..<width {
                var acc: Float = tmp[x] * Float(r + 1)
                for k in 1...r { acc += tmp[min(height - 1, k) * width + x] }
                for y in 0..<height {
                    cur[y * width + x] = acc / win
                    let addY = min(height - 1, y + r + 1)
                    let subY = max(0, y - r)
                    acc += tmp[addY * width + x] - tmp[subY * width + x]
                }
            }
        }
        return cur.map { UInt8(max(0, min(255, Int($0 * 255.0 + 0.5)))) }
    }

    /// Separable 2D morphological erosion (min-filter) for crisp inner-edge wet pooling.
    private static func erodeGrayscale(_ src: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        var tmp = [UInt8](repeating: 0, count: width * height)
        var out = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                var m: UInt8 = 255
                let lo = max(0, x - radius)
                let hi = min(width - 1, x + radius)
                for k in lo...hi {
                    let v = src[row + k]
                    if v < m { m = v }
                }
                tmp[row + x] = m
            }
        }
        for y in 0..<height {
            let lo = max(0, y - radius)
            let hi = min(height - 1, y + radius)
            let row = y * width
            for x in 0..<width {
                var m: UInt8 = 255
                for k in lo...hi {
                    let v = tmp[k * width + x]
                    if v < m { m = v }
                }
                out[row + x] = m
            }
        }
        return out
    }

    // MARK: - Crisp Die-Cut Sticker Silhouettes (Channel A for Photo Mode)

    private static func drawStampStickerSilhouette(_ design: StampDesign, in cg: CGContext, size: CGFloat) {
        let c = CGPoint(x: size * 0.5, y: size * 0.5)
        cg.setFillColor(gray: 1.0, alpha: 1.0)
        switch design {
        case .hello84:
            cg.fillEllipse(in: CGRect(x: c.x - 244, y: c.y - 244, width: 488, height: 488))
        case .applePark:
            cg.fillEllipse(in: CGRect(x: c.x - 244, y: c.y - 208, width: 488, height: 416))
        case .silicon:
            let r = CGRect(x: c.x - 232, y: c.y - 232, width: 464, height: 464)
            cg.addPath(CGPath(roundedRect: r, cornerWidth: 96, cornerHeight: 96, transform: nil))
            cg.fillPath()
        case .aqua:
            let scallops = 14
            let outerR: CGFloat = 212
            let path = CGMutablePath()
            for i in 0..<scallops {
                let a0 = CGFloat(i) * (.pi * 2.0 / CGFloat(scallops))
                let a1 = CGFloat(i + 1) * (.pi * 2.0 / CGFloat(scallops))
                let am = (a0 + a1) * 0.5
                let p0 = CGPoint(x: c.x + cos(a0) * outerR, y: c.y + sin(a0) * outerR)
                let pc = CGPoint(x: c.x + cos(am) * (outerR + 36), y: c.y + sin(am) * (outerR + 36))
                let p1 = CGPoint(x: c.x + cos(a1) * outerR, y: c.y + sin(a1) * outerR)
                if i == 0 { path.move(to: p0) }
                path.addQuadCurve(to: p1, control: pc)
            }
            path.closeSubpath()
            cg.addPath(path); cg.fillPath()
        case .metalForge:
            let r = CGRect(x: c.x - 230, y: c.y - 230, width: 460, height: 460)
            cg.addPath(CGPath(roundedRect: r, cornerWidth: 68, cornerHeight: 68, transform: nil))
            cg.fillPath()
        case .cupertino:
            let petals = 18
            let baseR: CGFloat = 210
            let path = CGMutablePath()
            for i in 0..<petals {
                let a0 = CGFloat(i) * (.pi * 2.0 / CGFloat(petals))
                let a1 = CGFloat(i + 1) * (.pi * 2.0 / CGFloat(petals))
                let am = (a0 + a1) * 0.5
                let p0 = CGPoint(x: c.x + cos(a0) * baseR, y: c.y + sin(a0) * baseR)
                let pc = CGPoint(x: c.x + cos(am) * (baseR + 36), y: c.y + sin(am) * (baseR + 36))
                let p1 = CGPoint(x: c.x + cos(a1) * baseR, y: c.y + sin(a1) * baseR)
                if i == 0 { path.move(to: p0) }
                path.addQuadCurve(to: p1, control: pc)
            }
            path.closeSubpath()
            cg.addPath(path); cg.fillPath()
        }
    }

    // MARK: - 6 Chunky, Chubby Cute Eki Rubber Stamp Designs (Solid Ink Relief + Carved Negative Space)

    private static func drawStampArtwork(_ design: StampDesign, in cg: CGContext, size: CGFloat) {
        let c = CGPoint(x: size * 0.5, y: size * 0.5)
        cg.setStrokeColor(gray: 1.0, alpha: 1.0)
        cg.setFillColor(gray: 1.0, alpha: 1.0)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        switch design {
        case .hello84:
            // Chubby Kawaii Happy Mac Eki Seal: fat outer ring, pearl beads, chunky arched lettering, solid-ink chubby CRT!
            drawCircle(cg, center: c, radius: 224, lineWidth: 22)
            for i in 0..<24 {
                let a = CGFloat(i) * (.pi * 2.0 / 24.0)
                let p = CGPoint(x: c.x + cos(a) * 199, y: c.y + sin(a) * 199)
                cg.fillEllipse(in: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
            }
            drawArchedText("CUPERTINO · 84", in: cg, center: c, radius: 162, top: true, fontSize: 35, tracking: 0.145)
            drawArchedText("HELLO!", in: cg, center: c, radius: 166, top: false, fontSize: 42, tracking: 0.21)
            drawFourPointStar(cg, center: CGPoint(x: c.x - 160, y: c.y + 4), radius: 18)
            drawFourPointStar(cg, center: CGPoint(x: c.x + 160, y: c.y + 4), radius: 18)

            // Big chubby SOLID-INK Macintosh silhouette (huge juicy wet-ink surface!)
            let footR = CGRect(x: c.x - 74, y: c.y + 52, width: 148, height: 34)
            cg.addPath(CGPath(roundedRect: footR, cornerWidth: 16, cornerHeight: 16, transform: nil))
            cg.fillPath()
            let bodyR = CGRect(x: c.x - 84, y: c.y - 82, width: 168, height: 152)
            cg.addPath(CGPath(roundedRect: bodyR, cornerWidth: 34, cornerHeight: 34, transform: nil))
            cg.fillPath()

            // Carved negative-space CRT screen + cute chin details
            cg.setFillColor(gray: 0.0, alpha: 1.0)
            let scrR = CGRect(x: c.x - 62, y: c.y - 62, width: 124, height: 84)
            cg.addPath(CGPath(roundedRect: scrR, cornerWidth: 20, cornerHeight: 20, transform: nil))
            cg.fillPath()
            // Floppy slot & cute apple badge cutout on chin
            let slotR = CGRect(x: c.x + 4, y: c.y + 39, width: 54, height: 12)
            cg.addPath(CGPath(roundedRect: slotR, cornerWidth: 6, cornerHeight: 6, transform: nil))
            cg.fillPath()
            cg.fillEllipse(in: CGRect(x: c.x - 58, y: c.y + 34, width: 22, height: 22))

            // Chubby kawaii happy face inside the screen (back to solid ink)
            cg.setFillColor(gray: 1.0, alpha: 1.0)
            cg.setStrokeColor(gray: 1.0, alpha: 1.0)
            cg.fillEllipse(in: CGRect(x: c.x - 36, y: c.y - 44, width: 19, height: 23))
            cg.fillEllipse(in: CGRect(x: c.x + 17, y: c.y - 44, width: 19, height: 23))
            // Tiny white eye-sparkle glints!
            cg.setFillColor(gray: 0.0, alpha: 1.0)
            cg.fillEllipse(in: CGRect(x: c.x - 31, y: c.y - 40, width: 6, height: 6))
            cg.fillEllipse(in: CGRect(x: c.x + 22, y: c.y - 40, width: 6, height: 6))
            // Cute cheeks & happy smile
            cg.setFillColor(gray: 1.0, alpha: 1.0)
            cg.fillEllipse(in: CGRect(x: c.x - 48, y: c.y - 18, width: 14, height: 9))
            cg.fillEllipse(in: CGRect(x: c.x + 34, y: c.y - 18, width: 14, height: 9))
            cg.setLineWidth(9.0)
            cg.addArc(center: CGPoint(x: c.x, y: c.y - 22), radius: 22, startAngle: 0.20 * .pi, endAngle: 0.80 * .pi, clockwise: false)
            cg.strokePath()

        case .applePark:
            // Chubby Kawaii Station Ticket Oval: thick plump oval, inverted solid-ink ribbons, super chunky donut ring!
            let outerOval = CGRect(x: c.x - 224, y: c.y - 188, width: 448, height: 376)
            let innerOval = CGRect(x: c.x - 196, y: c.y - 160, width: 392, height: 320)
            cg.setLineWidth(22.0); cg.strokeEllipse(in: outerOval)
            cg.setLineWidth(7.0); cg.strokeEllipse(in: innerOval)

            // Top & bottom chunky solid-ink pill banners with knocked-out white lettering
            drawInvertedBanner("APPLE PARK", in: cg, center: CGPoint(x: c.x, y: c.y - 118), width: 256, height: 48, fontSize: 33)
            drawInvertedBanner("CUPERTINO", in: cg, center: CGPoint(x: c.x, y: c.y + 118), width: 236, height: 46, fontSize: 31)

            // Super-fat chubby spaceship donut ring (solid 44px band!)
            drawCircle(cg, center: c, radius: 74, lineWidth: 44)
            // Carve 8 cute rounded panoramic window pills around the donut
            cg.setFillColor(gray: 0.0, alpha: 1.0)
            for i in 0..<8 {
                let a = CGFloat(i) * (.pi * 2.0 / 8.0) + .pi / 8.0
                cg.saveGState()
                cg.translateBy(x: c.x + cos(a) * 74, y: c.y + sin(a) * 74)
                cg.rotate(by: a + .pi * 0.5)
                let winR = CGRect(x: -14, y: -6, width: 28, height: 12)
                cg.addPath(CGPath(roundedRect: winR, cornerWidth: 6, cornerHeight: 6, transform: nil))
                cg.fillPath()
                cg.restoreGState()
            }

            // Fluffy kawaii courtyard trees (solid ink puffs in the donut center!)
            cg.setFillColor(gray: 1.0, alpha: 1.0)
            let treePuffs: [(CGFloat, CGFloat, CGFloat)] = [
                (-16, -10, 18), (15, -12, 19), (0, -20, 17), (-14, 14, 17), (15, 13, 18), (0, 4, 20)
            ]
            for (dx, dy, r) in treePuffs {
                cg.fillEllipse(in: CGRect(x: c.x + dx - r, y: c.y + dy - r, width: r * 2, height: r * 2))
            }
            // Tiny carved kawaii smiley/leaf dots inside the courtyard canopy
            cg.setFillColor(gray: 0.0, alpha: 1.0)
            cg.fillEllipse(in: CGRect(x: c.x - 14, y: c.y - 6, width: 8, height: 8))
            cg.fillEllipse(in: CGRect(x: c.x + 8, y: c.y - 10, width: 7, height: 7))
            cg.fillEllipse(in: CGRect(x: c.x - 2, y: c.y + 8, width: 8, height: 8))
            cg.setFillColor(gray: 1.0, alpha: 1.0)

            // Left & right chunky solid-ink station badges with knocked-out white labels
            drawInvertedBanner("AP", in: cg, center: CGPoint(x: c.x - 144, y: c.y), width: 66, height: 50, fontSize: 30)
            drawInvertedBanner("01", in: cg, center: CGPoint(x: c.x + 144, y: c.y), width: 66, height: 50, fontSize: 30)

        case .silicon:
            // Chubby Kawaii Squircle M-Chip Seal: plump rounded frame + big solid-ink chip with chubby stubby legs!
            let outerR = CGRect(x: c.x - 214, y: c.y - 214, width: 428, height: 428)
            let innerR = CGRect(x: c.x - 188, y: c.y - 188, width: 376, height: 376)
            cg.setLineWidth(22.0)
            cg.addPath(CGPath(roundedRect: outerR, cornerWidth: 88, cornerHeight: 88, transform: nil))
            cg.strokePath()
            cg.setLineWidth(7.0)
            cg.addPath(CGPath(roundedRect: innerR, cornerWidth: 70, cornerHeight: 70, transform: nil))
            cg.strokePath()

            // Fat stubby chubby pins on all 4 sides
            cg.setLineWidth(18.0)
            for k in -1...1 {
                let off = CGFloat(k) * 44.0
                cg.move(to: CGPoint(x: c.x + off, y: c.y - 82)); cg.addLine(to: CGPoint(x: c.x + off, y: c.y - 114)); cg.strokePath()
                cg.move(to: CGPoint(x: c.x + off, y: c.y + 82)); cg.addLine(to: CGPoint(x: c.x + off, y: c.y + 114)); cg.strokePath()
                cg.move(to: CGPoint(x: c.x - 86, y: c.y + off)); cg.addLine(to: CGPoint(x: c.x - 118, y: c.y + off)); cg.strokePath()
                cg.move(to: CGPoint(x: c.x + 86, y: c.y + off)); cg.addLine(to: CGPoint(x: c.x + 118, y: c.y + off)); cg.strokePath()
            }

            // Big plump SOLID-INK chip package (huge juicy wet-ink area!)
            let dieR = CGRect(x: c.x - 94, y: c.y - 90, width: 188, height: 180)
            cg.addPath(CGPath(roundedRect: dieR, cornerWidth: 42, cornerHeight: 42, transform: nil))
            cg.fillPath()

            // Carved-out giant chunky white "M" + kawaii corner sparkle inside the solid chip!
            drawCenteredText("M", in: cg, center: CGPoint(x: c.x - 6, y: c.y + 4), fontSize: 112, weight: .heavy, gray: 0.0)
            cg.setFillColor(gray: 0.0, alpha: 1.0)
            drawFourPointStar(cg, center: CGPoint(x: c.x + 56, y: c.y - 48), radius: 20)
            cg.fillEllipse(in: CGRect(x: c.x - 74, y: c.y - 70, width: 12, height: 12))
            cg.fillEllipse(in: CGRect(x: c.x - 74, y: c.y + 58, width: 12, height: 12))
            cg.fillEllipse(in: CGRect(x: c.x + 62, y: c.y + 58, width: 12, height: 12))
            cg.setFillColor(gray: 1.0, alpha: 1.0)

            drawCenteredText("SILICON", in: cg, center: CGPoint(x: c.x, y: c.y - 148), fontSize: 38, weight: .heavy)
            drawCenteredText("120 HZ", in: cg, center: CGPoint(x: c.x, y: c.y + 150), fontSize: 36, weight: .heavy)

        case .aqua:
            // Chubby Kawaii Mochi-Scallop Water Droplet Seal: 14 fat flower scallops + plump smiling jelly droplet!
            let scallops = 14
            let outerR: CGFloat = 198
            let path = CGMutablePath()
            for i in 0..<scallops {
                let a0 = CGFloat(i) * (.pi * 2.0 / CGFloat(scallops))
                let a1 = CGFloat(i + 1) * (.pi * 2.0 / CGFloat(scallops))
                let am = (a0 + a1) * 0.5
                let p0 = CGPoint(x: c.x + cos(a0) * outerR, y: c.y + sin(a0) * outerR)
                let pc = CGPoint(x: c.x + cos(am) * (outerR + 34), y: c.y + sin(am) * (outerR + 34))
                let p1 = CGPoint(x: c.x + cos(a1) * outerR, y: c.y + sin(a1) * outerR)
                if i == 0 { path.move(to: p0) }
                path.addQuadCurve(to: p1, control: pc)
            }
            path.closeSubpath()
            cg.setLineWidth(20.0)
            cg.addPath(path); cg.strokePath()
            drawCircle(cg, center: c, radius: 178, lineWidth: 7.0)

            // Giant plump SOLID-INK chubby water droplet (amazing wet ink surface!)
            let drop = CGMutablePath()
            drop.move(to: CGPoint(x: c.x, y: c.y - 102))
            drop.addCurve(to: CGPoint(x: c.x + 82, y: c.y + 14), control1: CGPoint(x: c.x + 42, y: c.y - 54), control2: CGPoint(x: c.x + 82, y: c.y - 24))
            drop.addArc(center: CGPoint(x: c.x, y: c.y + 14), radius: 82, startAngle: 0, endAngle: .pi, clockwise: false)
            drop.addCurve(to: CGPoint(x: c.x, y: c.y - 102), control1: CGPoint(x: c.x - 82, y: c.y - 24), control2: CGPoint(x: c.x - 42, y: c.y - 54))
            drop.closeSubpath()
            cg.addPath(drop); cg.fillPath()

            // Two cute plump mini splash drops!
            cg.fillEllipse(in: CGRect(x: c.x - 114, y: c.y - 26, width: 24, height: 24))
            cg.fillEllipse(in: CGRect(x: c.x + 92, y: c.y - 14, width: 20, height: 20))

            // Carved smooth jelly-bean gloss highlight + adorable kawaii smiling face inside the droplet!
            cg.setFillColor(gray: 0.0, alpha: 1.0)
            cg.setStrokeColor(gray: 0.0, alpha: 1.0)
            cg.setLineCap(.round)
            cg.setLineWidth(14.0)
            cg.addArc(center: CGPoint(x: c.x - 4, y: c.y + 12), radius: 52, startAngle: .pi * 1.16, endAngle: .pi * 1.44, clockwise: false)
            cg.strokePath()
            cg.fillEllipse(in: CGRect(x: c.x - 58, y: c.y + 4, width: 14, height: 14))
            // Kawaii eyes + cheeks + smile carved right into the plump droplet belly
            cg.fillEllipse(in: CGRect(x: c.x - 36, y: c.y + 8, width: 20, height: 22))
            cg.fillEllipse(in: CGRect(x: c.x + 16, y: c.y + 8, width: 20, height: 22))
            cg.setLineWidth(9.0)
            cg.addArc(center: CGPoint(x: c.x, y: c.y + 26), radius: 18, startAngle: 0.18 * .pi, endAngle: 0.82 * .pi, clockwise: false)
            cg.strokePath()
            cg.setFillColor(gray: 1.0, alpha: 1.0)
            cg.setStrokeColor(gray: 1.0, alpha: 1.0)

            drawArchedText("AQUA · 01", in: cg, center: c, radius: 142, top: true, fontSize: 35, tracking: 0.175)
            drawArchedText("GEL DROP", in: cg, center: c, radius: 145, top: false, fontSize: 35, tracking: 0.19)

        case .metalForge:
            // Chubby Kawaii Hanko Postage Frame + Bold Solid-Faceted 3D Gem Cube!
            let outerSq = CGRect(x: c.x - 210, y: c.y - 210, width: 420, height: 420)
            let innerSq = CGRect(x: c.x - 182, y: c.y - 182, width: 364, height: 364)
            cg.setLineWidth(22.0)
            cg.addPath(CGPath(roundedRect: outerSq, cornerWidth: 56, cornerHeight: 56, transform: nil))
            cg.strokePath()
            cg.setLineWidth(7.0)
            cg.addPath(CGPath(roundedRect: innerSq, cornerWidth: 38, cornerHeight: 38, transform: nil))
            cg.strokePath()

            // Solid-ink chunky header & footer ribbons with carved white labels
            drawInvertedBanner("METAL 3", in: cg, center: CGPoint(x: c.x, y: c.y - 134), width: 248, height: 50, fontSize: 35)
            drawInvertedBanner("GPU FORGE", in: cg, center: CGPoint(x: c.x, y: c.y + 136), width: 256, height: 48, fontSize: 32)

            // Big plump 3D Isometric Cube with SOLID-INK facets & thick carved white seam grooves!
            let R: CGFloat = 92
            var pts: [CGPoint] = []
            for i in 0..<6 {
                let a = CGFloat(i) * (.pi / 3.0) - .pi / 2.0
                pts.append(CGPoint(x: c.x + cos(a) * R, y: c.y + sin(a) * R))
            }
            // Fill entire hexagon solid ink first with thick rounded outline for chubby corners!
            cg.setLineWidth(22.0)
            cg.move(to: pts[0])
            for i in 1..<6 { cg.addLine(to: pts[i]) }
            cg.closePath()
            cg.drawPath(using: .fillStroke)

            // Carve out the left facet interior so the 3D shading pops dramatically!
            cg.setFillColor(gray: 0.0, alpha: 1.0)
            cg.setStrokeColor(gray: 0.0, alpha: 1.0)
            let insetScale: CGFloat = 0.72
            func mixPt(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
                CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            let leftCenter = CGPoint(x: (c.x + pts[3].x + pts[4].x + pts[5].x) * 0.25, y: (c.y + pts[3].y + pts[4].y + pts[5].y) * 0.25)
            cg.move(to: mixPt(leftCenter, c, insetScale))
            cg.addLine(to: mixPt(leftCenter, pts[3], insetScale))
            cg.addLine(to: mixPt(leftCenter, pts[4], insetScale))
            cg.addLine(to: mixPt(leftCenter, pts[5], insetScale))
            cg.closePath(); cg.fillPath()

            // Thick carved white Y-seams separating the 3 chubby faces
            cg.setLineWidth(12.0)
            for idx in [1, 3, 5] {
                cg.move(to: c); cg.addLine(to: pts[idx]); cg.strokePath()
            }
            // Cute carved 4-point sparkle on top face + gloss stripes on right face!
            drawFourPointStar(cg, center: CGPoint(x: c.x, y: c.y - 44), radius: 22)
            cg.setLineWidth(9.0)
            cg.move(to: CGPoint(x: c.x + 24, y: c.y + 8)); cg.addLine(to: CGPoint(x: c.x + 58, y: c.y - 12)); cg.strokePath()
            cg.move(to: CGPoint(x: c.x + 24, y: c.y + 34)); cg.addLine(to: CGPoint(x: c.x + 58, y: c.y + 14)); cg.strokePath()
            cg.setFillColor(gray: 1.0, alpha: 1.0)
            cg.setStrokeColor(gray: 1.0, alpha: 1.0)

            // Cute flanking sparkles
            drawFourPointStar(cg, center: CGPoint(x: c.x - 134, y: c.y), radius: 18)
            drawFourPointStar(cg, center: CGPoint(x: c.x + 134, y: c.y), radius: 18)

        case .cupertino:
            // Chubby Kawaii Sunburst Petal Seal + Big Plump 5-Stripe Retro Apple/Peach Silhouette!
            let petals = 18
            let baseR: CGFloat = 198
            let path = CGMutablePath()
            for i in 0..<petals {
                let a0 = CGFloat(i) * (.pi * 2.0 / CGFloat(petals))
                let a1 = CGFloat(i + 1) * (.pi * 2.0 / CGFloat(petals))
                let am = (a0 + a1) * 0.5
                let p0 = CGPoint(x: c.x + cos(a0) * baseR, y: c.y + sin(a0) * baseR)
                let pc = CGPoint(x: c.x + cos(am) * (baseR + 34), y: c.y + sin(am) * (baseR + 34))
                let p1 = CGPoint(x: c.x + cos(a1) * baseR, y: c.y + sin(a1) * baseR)
                if i == 0 { path.move(to: p0) }
                path.addQuadCurve(to: p1, control: pc)
            }
            path.closeSubpath()
            cg.setLineWidth(19.0)
            cg.addPath(path); cg.strokePath()
            drawCircle(cg, center: c, radius: 178, lineWidth: 7.0)

            // Big plump retro 5-stripe fruit silhouette (huge chunky horizontal bars!)
            cg.saveGState()
            let fruitPath = CGMutablePath()
            fruitPath.addEllipse(in: CGRect(x: c.x - 86, y: c.y - 54, width: 172, height: 146))
            cg.addPath(fruitPath)
            cg.clip()
            for band in 0..<5 {
                let by = (c.y - 54) + CGFloat(band) * 30.0
                cg.fill(CGRect(x: c.x - 94, y: by, width: 188, height: 22.0))
            }
            cg.restoreGState()

            // Big chubby solid-ink leaf on top with carved white midrib vein!
            let leaf = CGMutablePath()
            leaf.move(to: CGPoint(x: c.x - 6, y: c.y - 56))
            leaf.addQuadCurve(to: CGPoint(x: c.x + 48, y: c.y - 114), control: CGPoint(x: c.x + 2, y: c.y - 112))
            leaf.addQuadCurve(to: CGPoint(x: c.x - 6, y: c.y - 56), control: CGPoint(x: c.x + 48, y: c.y - 60))
            leaf.closeSubpath()
            cg.addPath(leaf); cg.fillPath()
            cg.setStrokeColor(gray: 0.0, alpha: 1.0)
            cg.setLineWidth(5.5)
            cg.move(to: CGPoint(x: c.x + 6, y: c.y - 68))
            cg.addLine(to: CGPoint(x: c.x + 34, y: c.y - 98))
            cg.strokePath()
            cg.setStrokeColor(gray: 1.0, alpha: 1.0)

            drawFourPointStar(cg, center: CGPoint(x: c.x - 104, y: c.y - 30), radius: 19)
            drawFourPointStar(cg, center: CGPoint(x: c.x + 106, y: c.y + 22), radius: 17)

            drawArchedText("CUPERTINO", in: cg, center: c, radius: 142, top: true, fontSize: 36, tracking: 0.195)
            drawArchedText("ZEROKIT", in: cg, center: c, radius: 146, top: false, fontSize: 36, tracking: 0.21)
        }
    }

    private static func drawInvertedBanner(_ text: String, in cg: CGContext, center: CGPoint, width: CGFloat, height: CGFloat, fontSize: CGFloat) {
        let r = CGRect(x: center.x - width * 0.5, y: center.y - height * 0.5, width: width, height: height)
        cg.setFillColor(gray: 1.0, alpha: 1.0)
        cg.addPath(CGPath(roundedRect: r, cornerWidth: height * 0.5, cornerHeight: height * 0.5, transform: nil))
        cg.fillPath()
        drawCenteredText(text, in: cg, center: CGPoint(x: center.x, y: center.y + 1), fontSize: fontSize, weight: .heavy, gray: 0.0)
        cg.setFillColor(gray: 1.0, alpha: 1.0)
    }

    private static func drawCircle(_ cg: CGContext, center: CGPoint, radius: CGFloat, lineWidth: CGFloat) {
        cg.setLineWidth(lineWidth)
        cg.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private static func drawFourPointStar(_ cg: CGContext, center: CGPoint, radius: CGFloat) {
        let inner = radius * 0.32
        cg.move(to: CGPoint(x: center.x, y: center.y - radius))
        cg.addLine(to: CGPoint(x: center.x + inner, y: center.y - inner))
        cg.addLine(to: CGPoint(x: center.x + radius, y: center.y))
        cg.addLine(to: CGPoint(x: center.x + inner, y: center.y + inner))
        cg.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        cg.addLine(to: CGPoint(x: center.x - inner, y: center.y + inner))
        cg.addLine(to: CGPoint(x: center.x - radius, y: center.y))
        cg.addLine(to: CGPoint(x: center.x - inner, y: center.y - inner))
        cg.closePath()
        cg.fillPath()
    }

    private enum StampTextWeight { case bold, heavy }

    private static func makeStampFont(size: CGFloat, weight: StampTextWeight) -> CTFont {
        // Plump, rounded Japanese eki stamp lettering (built into both macOS and iOS)
        if weight == .heavy {
            return CTFontCreateWithName("ArialRoundedMTBold" as CFString, size, nil)
        }
        return CTFontCreateWithName("ArialRoundedMTBold" as CFString, size, nil)
    }

    private static func drawCenteredText(_ text: String, in cg: CGContext, center: CGPoint, fontSize: CGFloat, weight: StampTextWeight, gray: CGFloat = 1.0) {
        let font = makeStampFont(size: fontSize, weight: weight)
        let color = CGColor(gray: gray, alpha: 1.0)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        cg.saveGState()
        cg.translateBy(x: center.x, y: center.y)
        cg.scaleBy(x: 1, y: -1)
        cg.setFillColor(color)
        cg.setStrokeColor(color)
        cg.setLineWidth(weight == .heavy ? max(1.6, fontSize * 0.045) : max(1.0, fontSize * 0.03))
        cg.setTextDrawingMode(.fillStroke)
        cg.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    private static func drawArchedText(_ text: String, in cg: CGContext, center: CGPoint, radius: CGFloat, top: Bool, fontSize: CGFloat, tracking: CGFloat) {
        let chars = Array(text)
        guard !chars.isEmpty else { return }
        let font = makeStampFont(size: fontSize, weight: .bold)
        let white = CGColor(gray: 1.0, alpha: 1.0)

        // Proportional angular spacing so spaces, dots, and narrow letters ('I', '1') sit naturally on the arch
        let weights: [CGFloat] = chars.map { ch in
            switch ch {
            case " ": return 0.45
            case "·", ".", "!", "I", "1": return 0.58
            case "M", "W": return 1.18
            default: return 1.0
            }
        }
        var centers: [CGFloat] = []
        var cursor: CGFloat = 0
        for w in weights {
            centers.append(cursor + w * 0.5)
            cursor += w
        }
        let mid = cursor * 0.5

        for (i, ch) in chars.enumerated() {
            if ch == " " { continue }
            let frac = centers[i] - mid
            let angle: CGFloat = top ? (-.pi * 0.5 + frac * tracking) : (.pi * 0.5 - frac * tracking)
            let px = center.x + cos(angle) * radius
            let py = center.y + sin(angle) * radius
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): white
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(ch), attributes: attrs))
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            cg.saveGState()
            cg.translateBy(x: px, y: py)
            cg.rotate(by: top ? (angle + .pi * 0.5) : (angle - .pi * 0.5))
            cg.scaleBy(x: 1, y: -1)
            cg.setFillColor(white)
            cg.setStrokeColor(white)
            cg.setLineWidth(max(1.4, fontSize * 0.042))
            cg.setTextDrawingMode(.fillStroke)
            cg.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
            CTLineDraw(line, cg)
            cg.restoreGState()
        }
    }

    // MARK: - Metal Shading Language (Guilloché Ticket + Die-Cut Photo Stickers + Two-Scale Ink + Eroded Pooling + Gyro Foil)

    public static let stampShaderMSL: String = #"""
    struct StampGPUInstance {
        float2 posNorm;
        float radiusNorm;
        float rotation;
        float4 colorRGBA;
        float4 meta0; // (atlasIndex, wetness, pressProgress, finishKind)
        float4 meta1; // (seed, effectiveTransfer, shimmer, pressureAngle)
        float4 meta2; // (isHeld, postLiftAge, holdDuration, 0)
    };

    struct StampStageUniforms {
        float2 stageSizePt;
        float2 tilt;
        float time;
        float paperMode;
        uint stampCount;
        float cornerRadiusPt;
        float2 hoverPosNorm;
        float hoverRadiusNorm;
        float hoverActive;
        float photoAspect;
        float hasPhotoTex;
        float _pad0;
        float _pad1;
        StampGPUInstance stamps[24];
    };

    inline float _zkHash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    inline float2 _zkHash22(float2 p) {
        float n = sin(dot(p, float2(41.0, 289.0)));
        return fract(float2(262144.0, 32768.0) * n);
    }

    inline float _zkNoise2D(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float a = _zkHash21(i);
        float b = _zkHash21(i + float2(1.0, 0.0));
        float c = _zkHash21(i + float2(0.0, 1.0));
        float d = _zkHash21(i + float2(1.0, 1.0));
        return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    }

    inline float _zkFBM(float2 p) {
        float v = 0.0;
        float amp = 0.5;
        for (int i = 0; i < 4; ++i) {
            v += amp * _zkNoise2D(p);
            p = p * 2.03 + float2(17.1, 31.7);
            amp *= 0.5;
        }
        return v;
    }

    // Subtle Japanese railway ticket guilloché security wave pattern
    inline float _zkGuillochePattern(float2 pPt) {
        float w1 = sin(pPt.y * 0.24 + sin(pPt.x * 0.055) * 2.4);
        float w2 = sin(pPt.y * 0.24 - sin(pPt.x * 0.055 + 1.57) * 2.4);
        float line1 = 1.0 - smoothstep(0.0, 0.22, abs(w1));
        float line2 = 1.0 - smoothstep(0.0, 0.22, abs(w2));
        float diag = 1.0 - smoothstep(0.0, 0.16, abs(sin((pPt.x + pPt.y) * 0.32)));
        return saturate(max(line1, line2) * 0.72 + diag * 0.28);
    }

    // Watercolor-inspired paper sheet height (tooth + grain + cellulose fibers) for tactile relief & granulation
    inline float _zkPaperHeight(float2 pPt) {
        float tooth = _zkFBM(pPt * 0.11);
        float grain = _zkNoise2D(pPt * 0.72);
        float fiberH = _zkNoise2D(float2(pPt.x * 0.14, pPt.y * 0.76));
        float fiberV = _zkNoise2D(float2(pPt.x * 0.74, pPt.y * 0.15));
        float fib = max(fiberH, fiberV);
        return saturate(tooth * 0.56 + grain * 0.24 + fib * 0.20);
    }

    // True Kubelka-Munk pigment optics (inspired by Backdrop's Watercolor shader!)
    inline float3 _zkKMReflect(float3 ks) {
        ks = max(ks, float3(0.0));
        return 1.0 + ks - sqrt(ks * ks + 2.0 * ks);
    }

    inline float3 _zkPigmentToKS(float3 srgbReflectance) {
        float3 r = clamp(srgbReflectance, float3(0.035), float3(0.97));
        return ((1.0 - r) * (1.0 - r)) / max(2.0 * r, float3(0.02));
    }

    fragment float4 stampStudioFragment(
        ZeroKitEffectVertexOut in [[stage_in]],
        constant StampStageUniforms& u [[buffer(0)]],
        texture2d<float> atlasTex [[texture(0)]],
        texture2d<float> photoTex [[texture(1)]]
    ) {
        constexpr sampler sAtlas(mag_filter::linear, min_filter::linear, address::clamp_to_edge);

        float2 stageSz = max(u.stageSizePt, float2(1.0));
        float2 pPt = in.uv * stageSz;
        float2 halfSz = stageSz * 0.5;

        // Exact rounded-rect card clip (sub-pixel AA)
        float rad = min(u.cornerRadiusPt, min(halfSz.x, halfSz.y));
        float2 qCard = abs(pPt - halfSz) - (halfSz - rad);
        float dCard = length(max(qCard, 0.0)) + min(max(qCard.x, qCard.y), 0.0) - rad;
        float cardAlpha = 1.0 - smoothstep(-0.75, 0.75, dCard);
        if (cardAlpha <= 0.001) {
            return float4(0.0);
        }

        // 1. Physical Paper Sheet Fields: height (tooth/grain/fibers), permeability (seepage), mottle (sizing)
        float paperHeight = _zkPaperHeight(pPt);
        float hL = _zkPaperHeight(pPt - float2(1.0, 0.0));
        float hR = _zkPaperHeight(pPt + float2(1.0, 0.0));
        float hD = _zkPaperHeight(pPt - float2(0.0, 1.0));
        float hU = _zkPaperHeight(pPt + float2(0.0, 1.0));
        float3 paperNormal = normalize(float3((hL - hR) * 2.6, (hU - hD) * 2.6, 1.0));
        float3 paperLight = normalize(float3(-0.52, -0.45, 0.72));
        float paperRelief = mix(1.0, clamp(dot(paperNormal, paperLight) / 0.72, 0.72, 1.18), 0.20);

        float paperPerm = saturate((_zkFBM(pPt * 0.038 + float2(7.2, 13.4)) - 0.5) * 1.85 + 0.5 + (paperHeight - 0.5) * 0.35);
        float paperMottle = _zkFBM(pPt * 0.015 + float2(21.7, 5.3));
        float paperTooth = _zkNoise2D(pPt * 1.48);
        float paperFiber = paperHeight;
        float fleck = smoothstep(0.955, 0.995, _zkNoise2D(pPt * 0.42 + float2(9.3, 4.1)));

        float2 centerNorm = (in.uv - 0.5) * 2.0;
        float vignette = saturate(1.0 - dot(centerNorm, centerNorm) * 0.14);

        bool isTicket = (u.paperMode < 0.5);
        bool isObsidian = (u.paperMode >= 0.5 && u.paperMode < 1.5);
        bool isPhoto = (u.paperMode >= 1.5);

        float3 col;
        if (isTicket) {
            // Warm Japanese railway ticket paper (#F7F3EC) + delicate celadon guilloché security waves!
            float3 washiBase = float3(0.968, 0.949, 0.910);
            float3 washiWarm = float3(0.916, 0.888, 0.836);
            col = mix(washiWarm, washiBase, saturate(paperHeight * 0.82 + 0.18));
            col = mix(col, float3(0.76, 0.71, 0.63), fleck * 0.20);

            float marginInset = 18.0;
            float insideTicket = step(marginInset + 3.0, pPt.x) * step(pPt.x, stageSz.x - marginInset - 3.0)
                               * step(marginInset + 3.0, pPt.y) * step(pPt.y, stageSz.y - marginInset - 3.0);
            float guill = _zkGuillochePattern(pPt);
            float3 guillCol = float3(0.75, 0.80, 0.76);
            col = mix(col, guillCol, guill * insideTicket * 0.26);

            float2 qFrame = abs(pPt - halfSz) - max(halfSz - marginInset, float2(4.0));
            float dFrame = abs(length(max(qFrame, 0.0)) + min(max(qFrame.x, qFrame.y), 0.0));
            float frameLine = 1.0 - smoothstep(0.0, 1.15, dFrame);
            col = mix(col, float3(0.52, 0.47, 0.40), frameLine * 0.22);

            float notchL = length(pPt - float2(0.0, halfSz.y));
            float notchR = length(pPt - float2(stageSz.x, halfSz.y));
            float notchMask = 1.0 - smoothstep(8.5, 10.5, min(notchL, notchR));
            col = mix(col, float3(0.68, 0.64, 0.58), notchMask * 0.55);
            col *= paperRelief * (0.93 + 0.07 * vignette);
        } else if (isObsidian) {
            // Luxury Obsidian Collector Cardstock + subtle warm-gold guilloché filigree
            float3 obsBase = float3(0.094, 0.106, 0.145);
            float3 obsDeep = float3(0.062, 0.070, 0.098);
            col = mix(obsDeep, obsBase, saturate(paperHeight * 0.88 + 0.12));
            col += float3(0.028, 0.032, 0.046) * fleck;

            float marginInset = 18.0;
            float insideTicket = step(marginInset + 3.0, pPt.x) * step(pPt.x, stageSz.x - marginInset - 3.0)
                               * step(marginInset + 3.0, pPt.y) * step(pPt.y, stageSz.y - marginInset - 3.0);
            float guill = _zkGuillochePattern(pPt);
            col = mix(col, float3(0.42, 0.36, 0.25), guill * insideTicket * 0.10);

            float2 qFrame = abs(pPt - halfSz) - max(halfSz - marginInset, float2(4.0));
            float dFrame = abs(length(max(qFrame, 0.0)) + min(max(qFrame.x, qFrame.y), 0.0));
            float frameLine = 1.0 - smoothstep(0.0, 1.15, dFrame);
            col = mix(col, float3(0.78, 0.68, 0.50), frameLine * 0.18);
            col *= mix(1.0, paperRelief, 0.65) * (0.86 + 0.14 * vignette);
        } else {
            // Photo Memory Mode: aspect-fill cover crop of real photography (or twilight fallback)
            if (u.hasPhotoTex > 0.5) {
                float stageAspect = stageSz.x / stageSz.y;
                float2 pUV = in.uv;
                if (stageAspect > u.photoAspect) {
                    float scaleY = u.photoAspect / stageAspect;
                    pUV.y = (pUV.y - 0.5) * scaleY + 0.5;
                } else {
                    float scaleX = stageAspect / u.photoAspect;
                    pUV.x = (pUV.x - 0.5) * scaleX + 0.5;
                }
                col = photoTex.sample(sAtlas, clamp(pUV, float2(0.0), float2(1.0))).rgb;
            } else {
                float3 sky = mix(float3(0.12, 0.16, 0.28), float3(0.32, 0.24, 0.38), in.uv.y);
                float bokeh1 = exp(-pow(length(in.uv - float2(0.28, 0.32)) * 4.5, 2.0));
                float bokeh2 = exp(-pow(length(in.uv - float2(0.74, 0.62)) * 3.8, 2.0));
                col = sky + float3(0.45, 0.28, 0.18) * bokeh1 * 0.5 + float3(0.18, 0.36, 0.52) * bokeh2 * 0.5;
            }
            col *= (0.90 + 0.10 * vignette);
        }

        // Tilt-driven overhead light vectors (iOS CoreMotion Gyroscope / macOS Cursor Parallax)
        float2 tilt = clamp(u.tilt, float2(-1.2), float2(1.2));
        float3 V = float3(0.0, 0.0, 1.0);
        float3 L1 = normalize(float3(tilt.x * 1.65 + 0.22, tilt.y * 1.65 - 0.34, 0.78));
        float3 H1 = normalize(L1 + V);
        float3 L2 = normalize(float3(-tilt.x * 1.25 - 0.48, -tilt.y * 1.15 + 0.42, 0.86));
        float3 H2 = normalize(L2 + V);

        // Paper granulation & mottle factors (pigment settles into valleys where paperHeight < 0.5!)
        float granValleys = 1.0 + 0.52 * (0.5 - paperHeight) * 2.0;
        float mottleFactor = 1.0 + 0.18 * (paperMottle - 0.5) * 2.0;

        // 2. Render each stamped impression (back-to-front)
        uint count = min(u.stampCount, 24u);
        for (uint i = 0u; i < count; ++i) {
            StampGPUInstance st = u.stamps[i];
            float radiusPt = max(12.0, st.radiusNorm * stageSz.x);
            float2 centerPt = st.posNorm * stageSz;
            float2 deltaPt = pPt - centerPt;

            // Decisive, overdamped slam-in (tiny wood-on-paper compression squash, zero rubbery bounce!)
            float press = clamp(st.meta0.z, 0.0, 1.0);
            float isHeld = st.meta2.x;
            float postLiftAge = st.meta2.y;
            float holdDuration = st.meta2.z;
            float overleak = smoothstep(1.38, 2.53, holdDuration);
            float impactScale = mix(1.09, 1.0, press) * (isHeld > 0.5 ? 0.985 : 1.0);
            float2 scaledPt = deltaPt / (radiusPt * impactScale);

            if (abs(scaledPt.x) > 1.22 || abs(scaledPt.y) > 1.22) {
                continue;
            }

            float cs = cos(-st.rotation);
            float sn = sin(-st.rotation);
            float2 local = float2(scaledPt.x * cs - scaledPt.y * sn, scaledPt.x * sn + scaledPt.y * cs);
            if (abs(local.x) > 1.16 || abs(local.y) > 1.16) {
                continue;
            }

            float2 tileUV = clamp(local * 0.5 + 0.5, float2(0.004), float2(0.996));
            uint atlasIdx = min(5u, uint(st.meta0.x + 0.5));
            float2 tileOrigin = float2(float(atlasIdx % 3u), float(atlasIdx / 3u));
            float2 atlasUV = (tileOrigin + tileUV) / float2(3.0, 2.0);

            // R = crisp mask | G = Gaussian bleed | B = eroded inner core | A = die-cut sticker silhouette
            float4 rgba = atlasTex.sample(sAtlas, atlasUV);
            float mask = rgba.r;
            float bleed = rgba.g;
            float erodedCore = rgba.b;
            float stickerAlpha = rgba.a;

            // Subtle dark contact shadow while stamp handle is actively pressed down
            if (isHeld > 0.5 && stickerAlpha > 0.01) {
                float2 shUV = clamp((local - float2(0.025, 0.035)) * 0.5 + 0.5, float2(0.004), float2(0.996));
                float shA = atlasTex.sample(sAtlas, (tileOrigin + shUV) / float2(3.0, 2.0)).a;
                col *= (1.0 - shA * 0.14);
            }

            // PHOTO MEMORY MODE: crisp white vinyl die-cut sticker border + soft drop shadow
            float3 stampSubstrate = col;
            if (isPhoto) {
                float2 shLocal = local - float2(0.018, 0.036);
                float2 shTileUV = clamp(shLocal * 0.5 + 0.5, float2(0.004), float2(0.996));
                float shMask = atlasTex.sample(sAtlas, (tileOrigin + shTileUV) / float2(3.0, 2.0)).a;
                col *= (1.0 - shMask * (1.0 - stickerAlpha) * 0.34);

                if (stickerAlpha > 0.01) {
                    float3 vinylWhite = float3(0.975, 0.968, 0.952) * mix(1.0, paperRelief, 0.45);
                    col = mix(col, vinylWhite, stickerAlpha);
                    stampSubstrate = vinylWhite;
                }
            }

            // Emboss / water meniscus gradient from Channel G
            float2 duv = float2(1.0 / 1536.0, 1.0 / 1024.0) * 2.5;
            float gR = atlasTex.sample(sAtlas, atlasUV + float2(duv.x, 0.0)).g;
            float gL = atlasTex.sample(sAtlas, atlasUV - float2(duv.x, 0.0)).g;
            float gD = atlasTex.sample(sAtlas, atlasUV + float2(0.0, duv.y)).g;
            float gU = atlasTex.sample(sAtlas, atlasUV - float2(0.0, duv.y)).g;
            float2 grad = float2(gR - gL, gD - gU);

            float wetness = saturate(st.meta0.y);
            float finishKind = st.meta0.w;
            float seed = st.meta1.x;
            float effTransfer = clamp(st.meta1.y, 0.12, 1.35);
            float shimmerGain = clamp(st.meta1.z, 0.0, 1.6);
            float pressAngle = st.meta1.w;
            float padJitter = saturate(st.meta2.w);
            float appear = smoothstep(0.0, 0.24, press);

            // TACTILE NON-UNIFORM RUBBER-STAMP CONTACT PHYSICS:
            // - Quick light tap (`fullness` near 0): strongly tilted hand contact + off-center rubber-cushion
            //   hotspot + multi-scale dry-pad voids unique per stamp seed -> sketchy, patchy dried-out transfer
            //   that catches paper in different spots every time.
            // - Full firm hold (`fullness` -> 1): rubber compresses flat across the paper -> uniform, saturated,
            //   richly pooled impression!
            float fullness = saturate((effTransfer - 0.14) / 0.80);
            float uniformity = smoothstep(0.16, 0.90, fullness);
            float2 pressDir = float2(cos(pressAngle), sin(pressAngle));
            float spotAngle = pressAngle * 1.73 + padJitter * 6.28318 + seed * 0.41;
            float spotRad = 0.26 + 0.44 * padJitter;
            float2 hotspot = float2(cos(spotAngle), sin(spotAngle)) * spotRad;
            float spotContact = exp(-dot(local - hotspot, local - hotspot) * (1.25 + 0.75 * padJitter));
            float tiltContact = saturate(0.46 + dot(local, pressDir) * 0.64);
            float lowFreqPadWear = _zkFBM(local * 1.85 + float2(seed * 4.3, seed * 2.9));
            float midFreqPadGrain = _zkFBM(local * 4.8 + float2(-seed * 3.7, seed * 6.1));
            float highFreqTooth = _zkNoise2D(pPt * 1.55 + float2(seed * 5.7, seed * 2.3));
            float paperBump = (paperHeight - 0.5) * 2.0;

            // Unique per-stamp dry contact map (light taps transfer mostly around tilted edge / hotspot / damp patches)
            float dryContactMap = saturate(tiltContact * 0.40 + spotContact * 0.30 + lowFreqPadWear * 0.42 + (midFreqPadGrain - 0.5) * 0.30);
            float contactStrength = mix(dryContactMap * (0.72 + 0.42 * padJitter), 1.04, uniformity);

            // UNIFIED WET-INK PHYSICAL TRANSFER FOR BOTH DYE INKS AND METALLIC/SHIMMER INKS:
            // 1. Over-hold hand-slip micro-smudge + permeability-guided capillary seepage
            //    (dry quick taps don't bleed; sweet-spot holds stay crisp; holding >1.38s floods fine cutouts,
            //    smudges edges slightly, and wicks ragged ink puddles into the paper fibers!)
            float blotchNoise = _zkFBM(local * 3.1 + float2(seed * 2.1, -seed * 3.4));
            float wickNoise = _zkFBM(local * 7.6 + float2(-seed * 4.9, seed * 1.8));
            float overPuddle = overleak * smoothstep(0.28, 0.78, blotchNoise);
            if (overleak > 0.005) {
                float2 slipDir = float2(cos(pressAngle + 0.85), sin(pressAngle + 0.85));
                float slipMag = overleak * (0.022 + 0.018 * padJitter);
                float2 smUV = clamp((local - slipDir * slipMag) * 0.5 + 0.5, float2(0.004), float2(0.996));
                float4 smSample = atlasTex.sample(sAtlas, (tileOrigin + smUV) / float2(3.0, 2.0));
                mask = max(mask, smSample.r * overleak * 0.74);
                bleed = max(bleed, smSample.g * (0.72 + 0.28 * overleak));
                erodedCore = max(erodedCore, smSample.b * overleak * 0.55);
            }

            float settleProg = (isHeld > 0.5) ? (0.40 * press) : (0.40 + 0.60 * (1.0 - exp(-postLiftAge * 1.65)));
            float bleedScale = smoothstep(0.22, 0.80, fullness);
            // Gate capillary overleak strictly to the Gaussian ink halo (`bleed > 0`) so ragged tendrils
            // wick naturally outward from inked strokes without ever spawning detached blotches at tile corners!
            float haloGate = smoothstep(0.02, 0.24, bleed);
            float overleakSeep = overleak * haloGate * (0.22 + 0.14 * blotchNoise);
            float seepRadius = press * bleedScale * (0.04 + 0.13 * fullness + 0.10 * settleProg * (0.45 + 0.55 * wetness)) + overleakSeep;
            float permBias = haloGate * (
                (paperPerm - 0.5) * (0.28 + 0.22 * overleak) * (0.40 + 0.60 * settleProg) * bleedScale
                + (blotchNoise - 0.44) * 0.20 * overleak
                + (wickNoise - 0.50) * 0.12 * overleak
            );
            float capillarySeep = smoothstep(0.58 - seepRadius, 0.84 - seepRadius * 0.44, bleed + permBias) * haloGate;
            float inkField = max(mask, capillarySeep * bleedScale * (0.56 + 0.32 * fullness + 0.30 * overleak));
            if (inkField <= 0.008) {
                continue;
            }

            // 2. Dry-tap dropout vs full-hold uniform transfer:
            // On tiny light taps (`uniformity` ~ 0), threshold is high & dropoutWeight = 1.0 so un-inked
            // areas drop cleanly to 0.0 bare paper; on full holds, coverage locks in richly & evenly!
            float transferDrive = saturate(contactStrength * (0.30 + 0.90 * fullness) + overleak * 0.25);
            float voidThresh = mix(0.76, 0.04, transferDrive);
            float grainSignal = highFreqTooth * 0.44 + paperHeight * 0.24 + midFreqPadGrain * 0.22 + mask * 0.20;
            float toothTransfer = smoothstep(voidThresh, voidThresh + mix(0.18, 0.28, uniformity), grainSignal);
            float dropoutWeight = mix(1.0, 0.30 * (1.0 - 0.70 * overleak), uniformity);
            float inkCov = saturate(inkField * mix(1.0, toothTransfer, dropoutWeight) * appear);
            if (inkCov <= 0.005) {
                continue;
            }

            // 3. Eroded Inner-Edge Wet Pooling ("rubber-lip coffee ring") & Paper Valley Granulation
            float innerEdgePool = saturate((mask - erodedCore * 0.92) * 1.75);
            float seepRim = saturate((capillarySeep - mask) * 1.65) * max(settleProg * bleedScale, overleak * 0.85);
            float dryFrac = 1.0 - wetness;
            float gran = mix(1.0, granValleys, 0.24 + 0.76 * dryFrac);

            if (finishKind < 0.5) {
                // === BRANCH A: KUBELKA-MUNK DYE / PIGMENT WET INK ===
                float pigmentStrength = mix(0.26, 1.56, pow(fullness, 0.85)) * (1.0 + overleak * (0.32 + 0.78 * overPuddle));
                float pigmentLoad = inkCov * pigmentStrength * gran * mottleFactor
                                  * (1.0 + innerEdgePool * mix(0.18, 1.42, fullness) + seepRim * (0.42 + 0.65 * overleak));

                float3 baseKS = _zkPigmentToKS(st.colorRGBA.rgb);
                float3 ks = baseKS * pigmentLoad;
                float3 kmCol;
                if (isTicket || isPhoto) {
                    kmCol = stampSubstrate * _zkKMReflect(ks);
                } else {
                    float3 q = ks * 1.15;
                    float m = q.r + q.g + q.b;
                    float cover = 1.0 - exp(-pow(0.75 * m, 1.55));
                    float3 bodyTint = q * max(1.0, 1.45 / max(m, 1e-4));
                    float3 bodyCol = float3(0.95, 0.93, 0.90) * _zkKMReflect(bodyTint);
                    kmCol = mix(col * _zkKMReflect(q * 0.45), bodyCol, saturate(cover * inkCov));
                }

                if (wetness > 0.01) {
                    float wetVis = smoothstep(0.02, 0.72, wetness * inkCov);
                    float lw = dot(kmCol, float3(0.2126, 0.7152, 0.0722));
                    float3 wetRich = max(mix(float3(lw), kmCol, 1.30), float3(0.0)) * (1.0 - 0.20 * wetness);
                    kmCol = mix(kmCol, wetRich, wetVis);

                    float3 Nwet = normalize(float3(-grad * 4.8 + float2(paperBump, -paperBump) * 0.18, 1.0));
                    float broadSheen = pow(max(dot(Nwet, H1), 0.0), 16.0) * 0.26;
                    float crispMeniscus = pow(max(dot(Nwet, H1), 0.0), 38.0) * 0.70 + pow(max(dot(Nwet, H2), 0.0), 24.0) * 0.36;
                    float wetGlint = (broadSheen * (0.45 + 0.55 * erodedCore) + crispMeniscus * (0.35 + 0.70 * innerEdgePool)) * wetVis;
                    kmCol = saturate(kmCol + float3(1.0, 0.99, 0.96) * wetGlint * 0.54);
                }

                col = mix(col, saturate(kmCol), saturate(inkCov * 1.18));
            } else {
                // === BRANCH B: METALLIC & IRIDESCENT PIGMENT WET INK (Mica-Suspended Ink, NOT Foil!) ===
                // Suspended metallic mica & pearl flakes settle into paper grain and pool along the stamp's
                // wet inner edge, drying into a velvety paper-integrated metallic ink whose sheen glides with tilt!
                float brushed = (_zkNoise2D(float2(local.x * 84.0, local.y * 22.0) + seed * 5.0) - 0.5) * 0.14;
                float3 Nmica = normalize(float3(-grad * 4.8 + float2(paperBump * 0.28 + brushed, -paperBump * 0.26), 1.0));

                // Smooth lid-tilt / gyro light sweep across suspended mica pigments
                float sweepAxis = dot(local, float2(0.72, 0.68)) * 0.56 + tilt.x * 1.45 + tilt.y * 1.15;
                float bandBroad = 0.5 + 0.5 * sin(sweepAxis * 3.14159);
                float bandSharp = pow(saturate(0.5 + 0.5 * cos(sweepAxis * 3.14159 - 0.35)), 5.2);
                float bandGlint = pow(saturate(0.5 + 0.5 * cos(sweepAxis * 3.14159 + 0.75)), 14.0);
                float specMica = pow(max(dot(Nmica, H1), 0.0), 22.0) + pow(max(dot(Nmica, H2), 0.0), 18.0) * 0.48;

                // Fine suspended metallic/pearl pigment flecks winking in the ink bed
                float2 flakeGrid = pPt * 0.72 + float2(seed * 13.0, seed * 7.0);
                float2 flakeID = floor(flakeGrid);
                float2 rnd = _zkHash22(flakeID);
                float3 flakeN = normalize(float3((rnd.x - 0.5) * 1.40, (rnd.y - 0.5) * 1.40, 0.68));
                float flakeDot = max(dot(flakeN, H1), dot(flakeN, H2) * 0.92);
                float sparkle = pow(saturate(flakeDot), 30.0) * smoothstep(0.30, 0.86, _zkHash21(flakeID + 19.3));

                // Pigment density: lighter/translucent on quick dry taps, rich & concentrated in pooled rims on full holds!
                float poolBoost = 1.0 + innerEdgePool * mix(0.18, 0.78, fullness) + seepRim * 0.28;
                float sheenStrength = shimmerGain * (0.45 + 0.55 * fullness) * mix(0.84, 1.20, innerEdgePool);

                float3 metalCol;
                if (finishKind < 1.5) {
                    // Champagne Gold Metallic Pigment Ink (burnished antique-gold binder + luminous gold mica flash)
                    float3 inkBody = isTicket ? float3(0.42, 0.29, 0.09) : float3(0.48, 0.35, 0.14);
                    float3 midGold = isTicket ? float3(0.75, 0.56, 0.22) : float3(0.84, 0.68, 0.36);
                    float3 brightGold = float3(1.00, 0.91, 0.64);
                    metalCol = mix(inkBody, midGold, saturate(0.18 + 0.72 * bandBroad));
                    metalCol = mix(metalCol, brightGold, saturate((bandSharp * 0.72 + specMica * 0.58) * sheenStrength));
                    metalCol += float3(1.00, 0.92, 0.68) * (bandGlint * 0.44 + sparkle * 1.15) * sheenStrength;
                } else if (finishKind < 2.5) {
                    // Rose Gold Metallic Pigment Ink (warm copper-rose binder + peach-gold mica flash)
                    float3 inkBody = isTicket ? float3(0.45, 0.18, 0.17) : float3(0.48, 0.22, 0.20);
                    float3 midRose = isTicket ? float3(0.77, 0.42, 0.38) : float3(0.86, 0.54, 0.49);
                    float3 brightPeach = float3(1.00, 0.82, 0.74);
                    metalCol = mix(inkBody, midRose, saturate(0.18 + 0.72 * bandBroad));
                    metalCol = mix(metalCol, brightPeach, saturate((bandSharp * 0.72 + specMica * 0.58) * sheenStrength));
                    metalCol += float3(1.00, 0.84, 0.76) * (bandGlint * 0.44 + sparkle * 1.05) * sheenStrength;
                } else if (finishKind < 3.5) {
                    // Liquid Silver Metallic Pigment Ink (pewter-slate ink binder + crisp chrome-silver mica flash)
                    float3 inkBody = isTicket ? float3(0.24, 0.27, 0.35) : float3(0.32, 0.36, 0.44);
                    float3 midSilver = isTicket ? float3(0.60, 0.65, 0.74) : float3(0.78, 0.82, 0.90);
                    float3 brightSilver = float3(0.97, 0.99, 1.00);
                    metalCol = mix(inkBody, midSilver, saturate(0.18 + 0.74 * bandBroad));
                    metalCol = mix(metalCol, brightSilver, saturate((bandSharp * 0.76 + specMica * 0.66) * sheenStrength));
                    metalCol += float3(0.95, 0.98, 1.00) * (bandGlint * 0.48 + sparkle * 1.15) * sheenStrength;
                } else {
                    // Iridescent Holo Prism Pigment Ink (deep chromatic ink binder + shifting prismatic mica sheen!)
                    float radial = length(local) * 0.16;
                    float bevelShift = dot(Nmica.xy, float2(0.68, -0.73)) * 0.28;
                    float phase = dot(local, float2(0.76, 0.65)) * 0.28 + radial + bevelShift + tilt.x * 0.98 + tilt.y * 0.78 + paperFiber * 0.10;
                    float3 irid = (isTicket ? 0.48 : 0.56) + (isTicket ? 0.42 : 0.40) * cos(6.28318 * (phase + float3(0.00, 0.31, 0.64)));
                    float3 inkCarrier = isTicket
                        ? mix(float3(0.24, 0.25, 0.40), float3(0.46, 0.44, 0.64), bandBroad)
                        : mix(float3(0.34, 0.38, 0.54), float3(0.68, 0.74, 0.88), bandBroad);
                    float holoSheen = saturate(0.42 + 0.58 * bandBroad + specMica * 0.50);
                    metalCol = mix(inkCarrier, irid, saturate(holoSheen * (0.64 + 0.24 * sheenStrength)));
                    metalCol = mix(metalCol, mix(irid * 1.25, float3(0.98, 0.99, 1.00), 0.55), saturate((bandSharp * 0.46 + specMica * 0.44) * sheenStrength));
                    float3 flakePrism = 0.52 + 0.46 * cos(6.28318 * (rnd.x + tilt.x * 0.9 + float3(0.00, 0.33, 0.67)));
                    metalCol += (irid * 0.50 + float3(0.28)) * bandGlint * 0.42 * sheenStrength;
                    metalCol += flakePrism * sparkle * 1.50 * sheenStrength;
                }

                // Integrate metallic ink into paper grain, rubber-lip pooling (darker concentrated edges!), over-hold binder bleed & wet meniscus gloss!
                float edgeDarken = mix(1.0, isTicket ? 0.70 : 0.82, innerEdgePool * mix(0.25, 0.85, fullness));
                float binderBleed = saturate(seepRim * 0.95 + overPuddle * 0.55) * overleak;
                metalCol *= mix(0.88, 1.06, paperRelief) * edgeDarken * mottleFactor * (1.0 - binderBleed * 0.34);
                if (wetness > 0.01) {
                    float wetVis = smoothstep(0.02, 0.70, wetness * inkCov);
                    // Fresh wet metallic ink looks deeper & richer with a glossy liquid meniscus dome
                    float3 wetDark = metalCol * (1.0 - 0.18 * wetness);
                    float3 Nwet = normalize(float3(-grad * 4.8 + float2(paperBump, -paperBump) * 0.18, 1.0));
                    float wetSpec = (pow(max(dot(Nwet, H1), 0.0), 34.0) * 0.62 + pow(max(dot(Nwet, H2), 0.0), 22.0) * 0.32) * (0.40 + 0.65 * innerEdgePool);
                    metalCol = saturate(mix(metalCol, wetDark, wetVis) + float3(1.0, 0.99, 0.96) * wetSpec * wetVis * 0.48);
                }

                // Opacity scales with transfer fullness & edge pooling so light taps stay delicately translucent & dry-spotted!
                float metallicAlpha = saturate(inkCov * mix(0.42, 0.98, pow(fullness, 0.72)) * min(1.18, poolBoost));
                col = mix(col, saturate(metalCol), metallicAlpha);
            }
        }

        // 3. Whisper-soft dashed placement reticle while hovering stage on macOS
        if (u.hoverActive > 0.5 && u.hoverPosNorm.x >= 0.0) {
            float2 hCenter = u.hoverPosNorm * stageSz;
            float hRad = max(14.0, u.hoverRadiusNorm * stageSz.x);
            float2 hd = pPt - hCenter;
            float dist = length(hd);
            float ring = 1.0 - smoothstep(0.6, 1.8, abs(dist - hRad));
            float ang = atan2(hd.y, hd.x);
            float dash = step(0.0, sin(ang * 24.0));
            float3 retCol = isTicket ? float3(0.25, 0.22, 0.20) : float3(0.95, 0.88, 0.74);
            col = mix(col, retCol, ring * dash * 0.30);
        }

        return float4(saturate(col), cardAlpha);
    }
    """#
}

/// Zero-asset procedural damped wooden stamp thud synthesizer (`AVAudioPlayer` over an in-memory 16-bit PCM WAV).
/// Plays a crisp, overdamped wood-on-paper contact thump (~110 ms) with subtle pitch variation for foil vs wet ink,
/// respecting the iOS hardware mute switch via `.ambient` audio session category.
public final class StampThudSound {
    private var inkPlayer: AVAudioPlayer?
    private var foilPlayer: AVAudioPlayer?
    private var sessionConfigured: Bool = false

    public init() {}

    public func play(isFoil: Bool) {
        configureSessionIfNeeded()
        let player: AVAudioPlayer?
        if isFoil {
            if foilPlayer == nil {
                foilPlayer = try? AVAudioPlayer(data: Self.makeThudWAV(baseFreqHz: 118.0, clickFreqHz: 1450.0, decayRate: 38.0))
                foilPlayer?.volume = 0.65
                foilPlayer?.prepareToPlay()
            }
            player = foilPlayer
        } else {
            if inkPlayer == nil {
                inkPlayer = try? AVAudioPlayer(data: Self.makeThudWAV(baseFreqHz: 84.0, clickFreqHz: 520.0, decayRate: 30.0))
                inkPlayer?.volume = 0.78
                inkPlayer?.prepareToPlay()
            }
            player = inkPlayer
        }
        guard let p = player else { return }
        p.currentTime = 0
        p.play()
    }

    private func configureSessionIfNeeded() {
        guard !sessionConfigured else { return }
        sessionConfigured = true
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        #endif
    }

    private static func makeThudWAV(baseFreqHz: Double, clickFreqHz: Double, decayRate: Double) -> Data {
        let sampleRate = 44_100
        let count = Int(Double(sampleRate) * 0.12) // 120 ms crisp damped wood thud
        var pcm = [Int16](repeating: 0, count: count)
        var rng: UInt32 = 0x51A4_BEEF

        for i in 0..<count {
            let t = Double(i) / Double(sampleRate)
            // Fast 2 ms attack -> exponential wood-body decay (zero ringing)
            let attack = min(1.0, t / 0.0022)
            let bodyEnv = attack * exp(-t * decayRate)
            let clickEnv = attack * exp(-t * 140.0)
            // Slight downward pitch bend on impact like a wooden block striking a desk
            let freq = baseFreqHz * (1.0 + 0.35 * exp(-t * 65.0))
            let body = sin(2.0 * .pi * freq * t) * 0.72 + sin(2.0 * .pi * freq * 1.92 * t) * 0.22
            // Filtered paper-contact micro-transient
            rng = rng &* 1664525 &+ 1013904223
            let white = (Double(rng & 0xFFFF) / 32767.5) - 1.0
            let click = (sin(2.0 * .pi * clickFreqHz * t) * 0.45 + white * 0.35) * clickEnv
            let sample = tanh((body * bodyEnv + click * 0.55) * 1.45) * 0.85
            pcm[i] = Int16(max(-32767.0, min(32767.0, sample * 32767.0)))
        }

        let dataSize = UInt32(count * 2)
        let chunkSize = UInt32(36) + dataSize
        var wav = Data(capacity: 44 + Int(dataSize))
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8); appendLE(chunkSize)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8); appendLE(UInt32(16)); appendLE(UInt16(1)); appendLE(UInt16(1))
        appendLE(UInt32(sampleRate)); appendLE(UInt32(sampleRate * 2)); appendLE(UInt16(2)); appendLE(UInt16(16))
        wav.append(contentsOf: "data".utf8); appendLE(dataSize)
        pcm.withUnsafeBytes { wav.append(contentsOf: $0) }
        return wav
    }
}
