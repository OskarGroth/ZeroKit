#if os(macOS)
import AppKit
import Foundation
import Metal
import ZeroKitCore

/// Cross-canvas GPU Liquid Glass backdrop sharing hub.
///
/// Allows a primary `ZeroKitCanvasView` (e.g. scrollable content stage) to publish its latest rendered
/// scene texture (zero CPU readback — pure GPU blit to a shared `.private` texture) so sibling floating
/// `ZeroKitCanvasView`s in the same `NSWindow` (floating HUD bar, floating sidebar, overlay toolbar)
/// refract the live 120 Hz Metal content underneath them through Liquid Glass automatically.
@MainActor
public final class ZeroKitBackdropShare {
    public private(set) var texture: MTLTexture?
    public private(set) var deviceRegistryID: UInt64 = 0
    public private(set) var validSizePx: SIMD2<Float> = .zero
    public private(set) var scale: Float = 2.0
    public private(set) var publisherFrameInWindowPt: CGRect = .zero
    public private(set) var generation: UInt64 = 0

    private var observers: [UUID: () -> Void] = [:]

    public init() {}

    @discardableResult
    public func addObserver(_ handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    public func removeObserver(_ token: UUID) {
        observers.removeValue(forKey: token)
    }

    /// Ensures a private GPU texture large enough to hold `(widthPx, heightPx)` exists on `device`.
    public func ensureTexture(device: MTLDevice, widthPx: Int, heightPx: Int, pixelFormat: MTLPixelFormat = .bgra8Unorm) -> MTLTexture? {
        let w = max(2, widthPx)
        let h = max(2, heightPx)
        if let tex = texture, deviceRegistryID == device.registryID, tex.width >= w, tex.height >= h, tex.pixelFormat == pixelFormat {
            return tex
        }
        // Round up to 64px buckets so live window resize never thrashes Metal texture allocation.
        let allocW = ((w + 63) / 64) * 64
        let allocH = ((h + 63) / 64) * 64
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: allocW, height: allocH, mipmapped: false)
        desc.storageMode = .private
        desc.usage = [.shaderRead, .renderTarget]
        texture = device.makeTexture(descriptor: desc)
        deviceRegistryID = texture != nil ? device.registryID : 0
        texture?.label = "ZeroKit.BackdropShare"
        return texture
    }

    /// Publishes the updated GPU texture metadata and wakes all subscribed sibling canvases.
    public func publish(
        widthPx: Int,
        heightPx: Int,
        scale: Float,
        publisherFrameInWindowPt: CGRect
    ) {
        self.validSizePx = SIMD2<Float>(Float(widthPx), Float(heightPx))
        self.scale = max(1.0, scale)
        self.publisherFrameInWindowPt = publisherFrameInWindowPt
        self.generation &+= 1
        for handler in observers.values {
            handler()
        }
    }

    /// Clears the published backdrop (e.g. when the publisher canvas detaches from its window).
    public func clear() {
        texture = nil
        deviceRegistryID = 0
        validSizePx = .zero
        generation &+= 1
        for handler in observers.values {
            handler()
        }
    }

    /// Computes the top-left-origin pixel offset of a consumer view inside the publisher's texture
    /// (both expressed in `NSWindow` bottom-left coordinates).
    public func consumerOffsetPx(consumerFrameInWindowPt: CGRect) -> SIMD2<Float> {
        let dxPt = Float(consumerFrameInWindowPt.minX - publisherFrameInWindowPt.minX)
        // Window Y increases upward; Metal texture Y increases downward from publisher's maxY!
        let dyPt = Float(publisherFrameInWindowPt.maxY - consumerFrameInWindowPt.maxY)
        return SIMD2<Float>(dxPt * scale, dyPt * scale)
    }
}
#endif
