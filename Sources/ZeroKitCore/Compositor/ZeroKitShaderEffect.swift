import CoreGraphics
import Foundation
import Metal
import simd

/// Errors thrown when compiling or running a `ShaderEffect`.

public enum ShaderEffectError: Error, CustomStringConvertible {
    case libraryCompilationFailed(String)
    case missingFragmentFunction(String)
    case pipelineCreationFailed(String)
    case offscreenExecutionFailed

    public var description: String {
        switch self {
        case .libraryCompilationFailed(let msg): return "ShaderEffect MSL compile error:\n\(msg)"
        case .missingFragmentFunction(let fn): return "ShaderEffect fragment function '\(fn)' not found."
        case .pipelineCreationFailed(let msg): return "ShaderEffect pipeline error: \(msg)"
        case .offscreenExecutionFailed: return "ShaderEffect offscreen execution failed."
        }
    }
}

/// Explicit, self-documenting custom MSL shader pass for `CompositorRenderHooks` (`preGlass`, `postGlass`, `overlay`).
///
/// Designed for zero-magic agent & developer authoring:
/// - **No implicitly injected uniforms:** Your MSL fragment shader declares its own explicit `struct Params` at `[[buffer(0)]]`
///   and textures at `[[texture(0)]]...`, and your Swift code passes that exact `Uniforms` struct directly.
/// - **Automatic pixel-format caching:** Lazily compiles and caches `MTLRenderPipelineState` per target `MTLPixelFormat`,
///   so the exact same effect renders cleanly in both `.bgra8Unorm` (SDR) and `.rgba16Float` (EDR / XDR) passes.
/// - **1-line GPU unit-testing:** Call `encodeOffscreenFloat32(...)` to read back exact `.rgba32Float` pixel vectors in tests.
///
/// Example fragment signature:
/// ```metal
/// struct MyParams { float time; float intensity; };
/// fragment float4 myEffect(ZeroKitEffectVertexOut in [[stage_in]],
///                          constant MyParams& params [[buffer(0)]]) {
///     return float4(in.uv.x, in.uv.y, params.intensity, 1.0);
/// }
/// ```
public final class ShaderEffect {
    public enum BlendMode: Sendable {
        case opaque
        case alpha
        case premultiplied
        case additive
    }

    public let device: MTLDevice
    public let fragmentFunctionName: String
    public let blendMode: BlendMode

    private let vertexFunction: MTLFunction
    private let fragmentFunction: MTLFunction
    private let binaryArchive: MTLBinaryArchive?
    private let strictBinaryArchive: Bool
    private let lock = NSLock()
    private var pipelineCache: [MTLPixelFormat: MTLRenderPipelineState] = [:]

    private static let effectVertexMSL = """
    struct _ZKEffectQuadUniforms {
        float4 rectNorm;   // x, y, w, h in [0, 1] viewport coordinates (top-left origin)
        float2 viewportPx; // target texture width, height in pixels
    };

    struct ZeroKitEffectVertexOut {
        float4 position [[position]];
        float2 uv;        // [0, 1] inside the effect rect (top-left origin)
        float2 pixelPos;  // pixel coordinates in target texture (top-left origin)
    };

    vertex ZeroKitEffectVertexOut _zkEffectQuadVertex(
        uint vid [[vertex_id]],
        constant _ZKEffectQuadUniforms& quad [[buffer(0)]]
    ) {
        constexpr float2 kCorners[6] = {
            float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
            float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
        };
        float2 c = kCorners[vid];
        float2 normPos = quad.rectNorm.xy + c * quad.rectNorm.zw;
        float2 ndc = float2(normPos.x * 2.0 - 1.0, 1.0 - normPos.y * 2.0);
        ZeroKitEffectVertexOut out;
        out.position = float4(ndc, 0.0, 1.0);
        out.uv = c;
        out.pixelPos = normPos * quad.viewportPx;
        return out;
    }
    """

    private struct QuadUniformsGPU {
        var rectNorm: SIMD4<Float>
        var viewportPx: SIMD2<Float>
        var _pad: SIMD2<Float> = .zero
    }

    public init(
        device: MTLDevice,
        mslSource: String,
        fragmentFunction: String,
        blendMode: BlendMode = .alpha,
        includeZeroKitCoreHelpers: Bool = false,
        binaryArchive: MTLBinaryArchive? = nil,
        strictBinaryArchive: Bool = false
    ) throws {
        self.device = device
        self.fragmentFunctionName = fragmentFunction
        self.blendMode = blendMode
        self.binaryArchive = binaryArchive
        self.strictBinaryArchive = strictBinaryArchive

        var fullSource = ""
        if includeZeroKitCoreHelpers {
            fullSource += ZeroKitShaderSource.sharedHeaderAndMath
            fullSource += "\n\n"
            fullSource += Self.effectVertexMSL
            fullSource += "\n\n"
        } else {
            fullSource += "#include <metal_stdlib>\nusing namespace metal;\n\n"
            fullSource += Self.effectVertexMSL
            fullSource += "\n\n"
        }
        fullSource += mslSource

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: fullSource, options: nil)
        } catch {
            throw ShaderEffectError.libraryCompilationFailed(error.localizedDescription)
        }
        guard let vFn = library.makeFunction(name: "_zkEffectQuadVertex") else {
            throw ShaderEffectError.missingFragmentFunction("_zkEffectQuadVertex")
        }
        guard let fFn = library.makeFunction(name: fragmentFunction) else {
            throw ShaderEffectError.missingFragmentFunction(fragmentFunction)
        }
        self.vertexFunction = vFn
        self.fragmentFunction = fFn
    }

    /// Zero-runtime-compile initializer binding precompiled `MTLLibrary` functions (e.g. from a bundled `.metallib`)
    /// with optional `MTLBinaryArchive` PSO acceleration. When `strictBinaryArchive` is `true`, archive misses throw
    /// instead of falling back to runtime ISA compilation.
    public init(
        device: MTLDevice,
        library: MTLLibrary,
        vertexFunction vertexFunctionName: String = "_zkEffectQuadVertex",
        fragmentFunction fragmentFunctionName: String,
        blendMode: BlendMode = .alpha,
        binaryArchive: MTLBinaryArchive? = nil,
        strictBinaryArchive: Bool = false
    ) throws {
        self.device = device
        self.fragmentFunctionName = fragmentFunctionName
        self.blendMode = blendMode
        self.binaryArchive = binaryArchive
        self.strictBinaryArchive = strictBinaryArchive

        let vFn: MTLFunction
        if let provided = library.makeFunction(name: vertexFunctionName) {
            vFn = provided
        } else if vertexFunctionName == "_zkEffectQuadVertex" {
            // Pull `_zkEffectQuadVertex` directly from ZeroKit's precompiled Core metallib (zero runtime MSL compile!).
            if let coreLib = CompositorSharedResources.precompiledCoreLibrary(for: device),
               let prebuilt = coreLib.makeFunction(name: "_zkEffectQuadVertex") {
                vFn = prebuilt
            } else {
                let vSrc = "#include <metal_stdlib>\nusing namespace metal;\n\n" + Self.effectVertexMSL
                let vLib = try device.makeLibrary(source: vSrc, options: nil)
                guard let fallback = vLib.makeFunction(name: "_zkEffectQuadVertex") else {
                    throw ShaderEffectError.missingFragmentFunction(vertexFunctionName)
                }
                vFn = fallback
            }
        } else {
            throw ShaderEffectError.missingFragmentFunction(vertexFunctionName)
        }
        guard let fFn = library.makeFunction(name: fragmentFunctionName) else {
            throw ShaderEffectError.missingFragmentFunction(fragmentFunctionName)
        }
        self.vertexFunction = vFn
        self.fragmentFunction = fFn
    }

    private func pipeline(for pixelFormat: MTLPixelFormat) throws -> MTLRenderPipelineState {
        lock.lock()
        if let cached = pipelineCache[pixelFormat] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertexFunction
        desc.fragmentFunction = fragmentFunction
        let att = desc.colorAttachments[0]!
        att.pixelFormat = pixelFormat
        switch blendMode {
        case .opaque:
            att.isBlendingEnabled = false
        case .alpha:
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        case .premultiplied:
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .one
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        case .additive:
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .one
            att.sourceAlphaBlendFactor = .zero
            att.destinationAlphaBlendFactor = .one
        }

        let built: MTLRenderPipelineState
        if let archive = binaryArchive {
            desc.binaryArchives = [archive]
            do {
                built = try device.makeRenderPipelineState(descriptor: desc, options: [.failOnBinaryArchiveMiss], reflection: nil)
            } catch let archiveErr {
                if strictBinaryArchive {
                    throw ShaderEffectError.pipelineCreationFailed("Strict binary archive miss: \(archiveErr.localizedDescription)")
                }
                desc.binaryArchives = nil
                do {
                    built = try device.makeRenderPipelineState(descriptor: desc)
                } catch {
                    throw ShaderEffectError.pipelineCreationFailed(error.localizedDescription)
                }
            }
        } else {
            do {
                built = try device.makeRenderPipelineState(descriptor: desc)
            } catch {
                throw ShaderEffectError.pipelineCreationFailed(error.localizedDescription)
            }
        }
        lock.lock()
        pipelineCache[pixelFormat] = built
        lock.unlock()
        return built
    }

    /// Encodes the custom shader into `pass.commandBuffer` preserving existing framebuffer pixels (`.loadAction = .load`).
    /// Automatically targets `pass.activeTargetTexture` (`sceneTexture ?? targetTexture` in `.background`/`.preGlass`,
    /// and `targetTexture` in `.postGlass`/`.overlay`) unless `targetOverride` is supplied.
    /// Pass `rectPt` to restrict rendering to a sub-rectangle in points, or `nil` for the full viewport.
    /// Returns `1` on draw or `0` if skipped/empty.
    @discardableResult
    public func encode<Uniforms>(
        into pass: CompositorPassContext,
        rectPt: CGRect? = nil,
        uniforms: Uniforms,
        textures: [MTLTexture] = [],
        targetOverride: MTLTexture? = nil
    ) -> Int {
        let target = targetOverride ?? pass.activeTargetTexture
        return encode(
            into: target,
            commandBuffer: pass.commandBuffer,
            viewportPx: pass.viewportPx,
            scale: pass.scale,
            rectPt: rectPt,
            uniforms: uniforms,
            textures: textures,
            loadAction: .load
        )
    }

    /// Overload with no fragment uniforms.
    @discardableResult
    public func encode(
        into pass: CompositorPassContext,
        rectPt: CGRect? = nil,
        textures: [MTLTexture] = [],
        targetOverride: MTLTexture? = nil
    ) -> Int {
        let target = targetOverride ?? pass.activeTargetTexture
        let none: UInt8? = nil
        return encodeOptional(
            into: target,
            commandBuffer: pass.commandBuffer,
            viewportPx: pass.viewportPx,
            scale: pass.scale,
            rectPt: rectPt,
            uniforms: none,
            textures: textures,
            loadAction: .load
        )
    }

    /// Low-level encoder into any `MTLTexture` + `MTLCommandBuffer`.
    @discardableResult
    public func encode<Uniforms>(
        into target: MTLTexture,
        commandBuffer: MTLCommandBuffer,
        viewportPx: SIMD2<Int>,
        scale: Float = 1.0,
        rectPt: CGRect? = nil,
        uniforms: Uniforms,
        textures: [MTLTexture] = [],
        loadAction: MTLLoadAction = .load
    ) -> Int {
        encodeOptional(
            into: target,
            commandBuffer: commandBuffer,
            viewportPx: viewportPx,
            scale: scale,
            rectPt: rectPt,
            uniforms: Optional.some(uniforms),
            textures: textures,
            loadAction: loadAction
        )
    }

    private func encodeOptional<Uniforms>(
        into target: MTLTexture,
        commandBuffer: MTLCommandBuffer,
        viewportPx: SIMD2<Int>,
        scale: Float,
        rectPt: CGRect?,
        uniforms: Uniforms?,
        textures: [MTLTexture],
        loadAction: MTLLoadAction
    ) -> Int {
        let vpW = max(1, min(viewportPx.x, target.width))
        let vpH = max(1, min(viewportPx.y, target.height))
        guard let pso = try? pipeline(for: target.pixelFormat) else { return 0 }

        let rectNorm: SIMD4<Float>
        if let r = rectPt {
            guard !r.isNull, !r.isEmpty, r.width > 0.25, r.height > 0.25 else { return 0 }
            let s = max(1.0, scale)
            let x = Float(r.origin.x) * s / Float(vpW)
            let y = Float(r.origin.y) * s / Float(vpH)
            let w = Float(r.width) * s / Float(vpW)
            let h = Float(r.height) * s / Float(vpH)
            rectNorm = SIMD4<Float>(x, y, w, h)
        } else {
            rectNorm = SIMD4<Float>(0, 0, 1, 1)
        }

        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = loadAction
        rp.colorAttachments[0].storeAction = .store
        if loadAction == .clear {
            rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        }
        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: rp) else { return 0 }
        enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(vpW), height: Double(vpH), znear: 0, zfar: 1))
        enc.setRenderPipelineState(pso)
        var quadU = QuadUniformsGPU(rectNorm: rectNorm, viewportPx: SIMD2<Float>(Float(vpW), Float(vpH)))
        enc.setVertexBytes(&quadU, length: MemoryLayout<QuadUniformsGPU>.stride, index: 0)

        if var u = uniforms {
            let strideLen = MemoryLayout<Uniforms>.stride
            if strideLen > 0 {
                // Stage into zero-initialized stride-sized bytes copying only valid `raw.count` (size) bytes,
                // avoiding any out-of-bounds read when `MemoryLayout<Uniforms>.size < stride`.
                var staging = [UInt8](repeating: 0, count: max(strideLen, MemoryLayout<Uniforms>.size))
                withUnsafeBytes(of: &u) { raw in
                    guard let src = raw.baseAddress else { return }
                    staging.withUnsafeMutableBytes { dst in
                        if let dstBase = dst.baseAddress {
                            dstBase.copyMemory(from: src, byteCount: raw.count)
                        }
                    }
                }
                staging.withUnsafeBytes { bufRaw in
                    guard let base = bufRaw.baseAddress else { return }
                    if staging.count <= 4096 {
                        enc.setFragmentBytes(base, length: staging.count, index: 0)
                    } else if let buf = device.makeBuffer(bytes: base, length: staging.count, options: .storageModeShared) {
                        enc.setFragmentBuffer(buf, offset: 0, index: 0)
                    }
                }
            }
        }
        for (i, tex) in textures.enumerated() {
            enc.setFragmentTexture(tex, index: i)
        }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        enc.endEncoding()
        return 1
    }

    /// Renders this effect offscreen into an exact `.rgba32Float` buffer (`width × height`) for deterministic GPU unit testing.
    public func encodeOffscreenFloat32<Uniforms>(
        commandQueue: MTLCommandQueue,
        width: Int,
        height: Int,
        uniforms: Uniforms,
        textures: [MTLTexture] = []
    ) throws -> [SIMD4<Float>] {
        let w = max(1, width)
        let h = max(1, height)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = device.zkCPUAccessibleTextureStorageMode
        guard let tex = device.makeTexture(descriptor: desc),
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw ShaderEffectError.offscreenExecutionFailed
        }
        let draws = encode(
            into: tex,
            commandBuffer: cmdBuf,
            viewportPx: SIMD2<Int>(w, h),
            scale: 1.0,
            rectPt: nil,
            uniforms: uniforms,
            textures: textures,
            loadAction: .clear
        )
        guard draws > 0 else { throw ShaderEffectError.offscreenExecutionFailed }
        #if os(macOS)
        if tex.storageMode == .managed {
            guard let blit = cmdBuf.makeBlitCommandEncoder() else {
                throw ShaderEffectError.offscreenExecutionFailed
            }
            blit.synchronize(resource: tex)
            blit.endEncoding()
        }
        #endif
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        guard cmdBuf.status == .completed else {
            throw ShaderEffectError.offscreenExecutionFailed
        }
        var out = [SIMD4<Float>](repeating: .zero, count: w * h)
        let bpr = w * MemoryLayout<SIMD4<Float>>.stride
        out.withUnsafeMutableBytes { ptr in
            if let base = ptr.baseAddress {
                tex.getBytes(base, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            }
        }
        return out
    }
}
