import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import simd

/// Showcase-owned homogeneous `1/w` 3D perspective & open-book V-fold camera transform applied
/// via `ShowcaseShaders` (`buffer(3)`), paired with exact closed-form CPU ray–plane
/// `project` / `unproject` so live text editing, selection, and orb dragging remain 1:1 in 3D.
public struct StagePerspective3D: Equatable, Sendable {
    public var amount: Float          // 0 = flat 2D, 1 = full 3D
    public var centerPt: SIMD2<Float> // Spread center in pt (spine lies at x = centerPt.x)
    public var pitchRad: Float        // X tilt (+ tilts top away from viewer, bottom toward viewer)
    public var yawRad: Float          // Y orbit/parallax rotation
    public var foldRad: Float         // Open-book V-fold angle per side around spine x = centerPt.x
    public var scaleFactor: Float     // Gentle camera pull-back (e.g. 0.90 at full 3D)
    public var perspDistPt: Float     // Focal distance in pt (e.g. 1350.0)
    public var glyphExtrudeDepthPt: Float // 3D extruded glyph thickness along page normal (0 = flat 2D ink)
    public var effectStrength: Float      // Optional generic 0..1 custom 3D effect strength
    public var reflectionPlaneYPt: Float  // Optional generic Y plane (pt) for planar reflections (> 0 enables)
    public var suppressDefaultGlyphPass: Bool // When true, ShowcaseRenderHooks own glyph rendering for layers in layerMask
    public var layerMask: UInt16          // Bitmask of affected RenderLayers (up to 16 layers)

    public static let flat = StagePerspective3D(
        amount: 0,
        centerPt: .zero,
        pitchRad: 0,
        yawRad: 0,
        foldRad: 0,
        scaleFactor: 1.0,
        perspDistPt: 1350.0,
        glyphExtrudeDepthPt: 0.0,
        effectStrength: 0.0,
        reflectionPlaneYPt: 0.0,
        suppressDefaultGlyphPass: false,
        layerMask: 0
    )

    public init(
        amount: Float,
        centerPt: SIMD2<Float>,
        pitchRad: Float,
        yawRad: Float,
        foldRad: Float,
        scaleFactor: Float = 1.0,
        perspDistPt: Float = 1350.0,
        glyphExtrudeDepthPt: Float = 0.0,
        effectStrength: Float = 0.0,
        reflectionPlaneYPt: Float = 0.0,
        suppressDefaultGlyphPass: Bool = false,
        layerMask: UInt16 = 1 << UInt16(RenderLayer.baseChrome.rawValue)
    ) {
        self.amount = amount
        self.centerPt = centerPt
        self.pitchRad = pitchRad
        self.yawRad = yawRad
        self.foldRad = foldRad
        self.scaleFactor = scaleFactor
        self.perspDistPt = max(200.0, perspDistPt)
        self.glyphExtrudeDepthPt = max(0.0, glyphExtrudeDepthPt)
        self.effectStrength = max(0.0, min(1.0, effectStrength))
        self.reflectionPlaneYPt = max(0.0, reflectionPlaneYPt)
        self.suppressDefaultGlyphPass = suppressDefaultGlyphPass
        self.layerMask = layerMask
    }

    public func isActive(forLayer layerIndex: Int) -> Bool {
        layerIndex >= 0 && layerIndex < 16 && amount > 0.0001 && ((layerMask & (1 << UInt16(layerIndex))) != 0)
    }

    /// Exact CPU mirror of the GPU vertex shader's 3D open-book projection with page-normal Z-lift.
    public func project(pagePt: CGPoint, liftZPt: Float = 0) -> (screenPt: CGPoint, w: Float) {
        guard amount > 0.0001 else { return (pagePt, 1.0) }
        let dx = Float(pagePt.x) - centerPt.x
        let dy = Float(pagePt.y) - centerPt.y

        let cf = cosf(foldRad), sf = sinf(foldRad)
        let side: Float = dx >= 0 ? 1.0 : -1.0
        let bx = dx * cf - side * sf * liftZPt
        let by = dy
        let bz = -abs(dx) * sf - cf * liftZPt

        let cp = cosf(pitchRad), sp = sinf(pitchRad)
        let y1 = by * cp + bz * sp
        let z1 = -by * sp + bz * cp

        let cy = cosf(yawRad), sy = sinf(yawRad)
        let x2 = bx * cy + z1 * sy
        let y2 = y1
        let z2 = -bx * sy + z1 * cy

        let w = max(0.28, 1.0 + z2 / perspDistPt)
        let screenX = centerPt.x + (x2 * scaleFactor) / w
        let screenY = centerPt.y + (y2 * scaleFactor) / w
        return (CGPoint(x: CGFloat(screenX), y: CGFloat(screenY)), w)
    }

    /// Exact closed-form ray–plane inverse of `project(pagePt:liftZPt:)` across both hinged book pages.
    public func unproject(screenPt: CGPoint, liftZPt: Float = 0) -> CGPoint {
        guard amount > 0.0001 else { return screenPt }
        let sfInv = 1.0 / max(0.05, scaleFactor)
        let u = (Float(screenPt.x) - centerPt.x) * sfInv
        let v = (Float(screenPt.y) - centerPt.y) * sfInv

        let cp = cosf(pitchRad), sp = sinf(pitchRad)
        let cy = cosf(yawRad), sy = sinf(yawRad)

        func inverseRotate(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let rx = p.x * cy - p.z * sy
            let ry = p.y
            let rz = p.x * sy + p.z * cy
            return SIMD3<Float>(rx, ry * cp - rz * sp, ry * sp + rz * cp)
        }

        let ob = inverseRotate(SIMD3<Float>(0, 0, -perspDistPt))
        let db = inverseRotate(SIMD3<Float>(u, v, perspDistPt))

        let cf = max(0.1, cosf(foldRad)), sf = sinf(foldRad)

        // Right page plane (dx >= 0)
        let numR = -liftZPt - (ob.x * sf + ob.z * cf)
        let denR = db.x * sf + db.z * cf
        if abs(denR) > 1e-5 {
            let wR = numR / denR
            let bxR = ob.x + wR * db.x
            let dxR = (bxR + sf * liftZPt) / cf
            if dxR >= -0.01 {
                let dyR = ob.y + wR * db.y
                return CGPoint(x: CGFloat(centerPt.x + dxR), y: CGFloat(centerPt.y + dyR))
            }
        }

        // Left page plane (dx <= 0)
        let numL = -liftZPt - (-ob.x * sf + ob.z * cf)
        let denL = -db.x * sf + db.z * cf
        if abs(denL) > 1e-5 {
            let wL = numL / denL
            let bxL = ob.x + wL * db.x
            let dxL = (bxL - sf * liftZPt) / cf
            let dyL = ob.y + wL * db.y
            return CGPoint(x: CGFloat(centerPt.x + dxL), y: CGFloat(centerPt.y + dyL))
        }
        return screenPt
    }
}

/// Showcase-owned GPU uniform payload bound at `buffer(3)` by `Compositor` when `ShowcaseShaders` is active.
/// Keeps `ZeroKitCore`'s `UIFrameUniformsGPU` at 80 bytes with zero Showcase/TimeMachine/Stage3D fields.
public struct ShowcaseFrameUniformsGPU: Sendable {
    public var eraAux: SIMD4<Float>     // x = retro (5 - eraProgress), y = timeline.rawValue, z = eraProgress, w = 0
    public var stage3D0: SIMD4<Float>   // centerPx.xy, perspDistPx, scaleFactor
    public var stage3D1: SIMD4<Float>   // pitchRad, yawRad, foldRad, amount
    public var stage3D2: SIMD4<Float>   // extrudeLiftPx, sliceMode, auxX, auxY

    public init(
        eraAux: SIMD4<Float> = SIMD4<Float>(0, 1, 5.0, 0),
        stage3D0: SIMD4<Float> = .zero,
        stage3D1: SIMD4<Float> = .zero,
        stage3D2: SIMD4<Float> = .zero
    ) {
        self.eraAux = eraAux
        self.stage3D0 = stage3D0
        self.stage3D1 = stage3D1
        self.stage3D2 = stage3D2
    }

    public func toBytes() -> [UInt8] {
        var copy = self
        return withUnsafeBytes(of: &copy) { Array($0) }
    }
}

/// Per-frame Showcase payload carried on `RenderScene.userPayload` (or read by `ShowcaseRenderHooks`).
public final class ShowcaseScenePayload {
    public let stage3D: StagePerspective3D
    public let eraAux: SIMD4<Float>

    public init(stage3D: StagePerspective3D, eraAux: SIMD4<Float>) {
        self.stage3D = stage3D
        self.eraAux = eraAux
    }
}

private enum ShowcaseStage3DStorageKey {}

public extension RenderContext {
    /// Showcase-owned 3D perspective stage state stored via per-frame `RenderContext.frameStorage`
    /// (reset automatically on every `beginFrame(...)`) and flushed to `buffer(3)` (`ShowcaseFrameUniformsGPU`).
    var stage3D: StagePerspective3D {
        get { (frameStorage[ObjectIdentifier(ShowcaseStage3DStorageKey.self)] as? StagePerspective3D) ?? .flat }
        set {
            frameStorage[ObjectIdentifier(ShowcaseStage3DStorageKey.self)] = newValue
            ensureShowcasePreFinishRegistered()
        }
    }
}
