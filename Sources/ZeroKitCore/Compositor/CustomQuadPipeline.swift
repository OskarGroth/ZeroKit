import Foundation
import Metal
import simd

/// Thread-safe, per-`(MTLDevice, MTLPixelFormat)` cached `MTLRenderPipelineState` wrapper for
/// instanced custom quads emitted via `RenderContext.addCustomQuad(...)`.
///
/// Consecutive quads sharing the same `CustomQuadPipeline` (and matching `fragmentUniforms`) are
/// automatically batched into a single 8-slot multi-texture instanced draw call inside `Compositor`'s
/// active `MTLRenderCommandEncoder`, honoring `RenderLayer`, `withOrderedGroup`, `withClip`,
/// `withOpacity`, and `withTransform` with zero extra render-pass overhead.
///
/// Shader binding contract:
/// - Vertex `buffer(0)`: `const device TexturedQuadInstance* instances` (192 B stride, 16-byte aligned)
/// - Vertex `buffer(1)`: `constant UIFrameUniforms& frame`
/// - Fragment `texture(0..7)`: `array<texture2d<float>, 8> rgbaTex` (indexed by `inst.texMeta.x`)
/// - Fragment `texture(8)`: `texture2d<float> videoYTex`
/// - Fragment `texture(9)`: `texture2d<float> videoCbCrTex`
/// - Fragment `texture(10)`: `texture2d<float> glassMipTex` (6-mip blurred backdrop pyramid)
/// - Fragment `texture(11)`: `texture2d<float> sceneTex` (sharp unblurred backdrop)
/// - Fragment `buffer(0)`: optional custom `fragmentUniforms` bytes (when provided on the draw command)
public final class CustomQuadPipeline: @unchecked Sendable {
    public let label: String
    private let libraryProvider: @Sendable (MTLDevice) -> MTLLibrary?
    private let vertexFunctionName: String
    private let fragmentFunctionName: String

    private struct CacheKey: Hashable {
        let deviceRegistryID: UInt64
        let pixelFormat: MTLPixelFormat
    }

    private let lock = NSLock()
    private var libraries: [UInt64: MTLLibrary] = [:]
    private var pipelines: [CacheKey: MTLRenderPipelineState] = [:]

    /// Creates a custom quad pipeline backed by a precompiled or caller-managed `MTLLibrary` provider.
    public init(
        label: String,
        vertexFunction: String,
        fragmentFunction: String,
        libraryProvider: @escaping @Sendable (MTLDevice) -> MTLLibrary?
    ) {
        self.label = label
        self.vertexFunctionName = vertexFunction
        self.fragmentFunctionName = fragmentFunction
        self.libraryProvider = libraryProvider
    }

    /// Creates a custom quad pipeline compiled once per `MTLDevice` from inline MSL source.
    public convenience init(
        label: String,
        mslSource: String,
        vertexFunction: String,
        fragmentFunction: String,
        includeZeroKitCoreHelpers: Bool = true
    ) {
        self.init(
            label: label,
            vertexFunction: vertexFunction,
            fragmentFunction: fragmentFunction,
            libraryProvider: { device in
                let fullSource: String
                if includeZeroKitCoreHelpers {
                    fullSource = ZeroKitShaderSource.sharedHeaderAndMath + "\n\n" + mslSource
                } else {
                    fullSource = "#include <metal_stdlib>\nusing namespace metal;\n\n" + mslSource
                }
                let opts = MTLCompileOptions()
                opts.fastMathEnabled = false
                return try? device.makeLibrary(source: fullSource, options: opts)
            }
        )
    }

    /// Returns a cached `MTLRenderPipelineState` compiled for `(device, pixelFormat)`.
    public func pipeline(for device: MTLDevice, pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        let key = CacheKey(deviceRegistryID: device.registryID, pixelFormat: pixelFormat)
        lock.lock()
        if let cached = pipelines[key] {
            lock.unlock()
            return cached
        }
        let existingLib = libraries[device.registryID]
        lock.unlock()

        let lib: MTLLibrary
        if let existingLib {
            lib = existingLib
        } else {
            guard let built = libraryProvider(device) else { return nil }
            lib = built
        }

        guard let vFn = lib.makeFunction(name: vertexFunctionName),
              let fFn = lib.makeFunction(name: fragmentFunctionName) else {
            return nil
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.label = label
        desc.vertexFunction = vFn
        desc.fragmentFunction = fFn
        desc.colorAttachments[0].pixelFormat = pixelFormat
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        desc.colorAttachments[0].sourceAlphaBlendFactor = .one
        desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pso = try? device.makeRenderPipelineState(descriptor: desc) else {
            return nil
        }

        lock.lock()
        if libraries[device.registryID] == nil {
            libraries[device.registryID] = lib
        }
        if let raced = pipelines[key] {
            lock.unlock()
            return raced
        }
        pipelines[key] = pso
        lock.unlock()
        return pso
    }
}
