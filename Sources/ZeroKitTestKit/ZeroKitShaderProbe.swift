#if os(macOS)
import Foundation
import Metal
import ZeroKitCore
import simd

/// Errors thrown by `ShaderProbe`.
/// Compatibility aliases for shader probe types.

public enum ShaderProbeError: Error, CustomStringConvertible {
    case noMetalDevice
    case commandQueueCreationFailed
    case libraryCompilationFailed(String)
    case missingFunction(String)
    case pipelineCreationFailed(String)
    case textureCreationFailed
    case commandBufferFailed
    case assertionFailed(String)

    public var description: String {
        switch self {
        case .noMetalDevice: return "No Metal GPU device available."
        case .commandQueueCreationFailed: return "Failed to create MTLCommandQueue."
        case .libraryCompilationFailed(let msg): return "Metal shader compilation failed:\n\(msg)"
        case .missingFunction(let fn): return "Metal function '\(fn)' not found in compiled library."
        case .pipelineCreationFailed(let msg): return "Metal pipeline creation failed: \(msg)"
        case .textureCreationFailed: return "Failed to allocate .rgba32Float probe texture."
        case .commandBufferFailed: return "Failed to execute probe MTLCommandBuffer."
        case .assertionFailed(let msg): return msg
        }
    }
}

/// Numerical `.rgba32Float` Metal GPU shader unit-testing oracle.
///
/// Renders any MSL fragment function (or 1-line MSL expression) into an offscreen IEEE-754 `.rgba32Float`
/// texture and reads back exact `[SIMD4<Float>]` values — preserving negative numbers, HDR > 1.0,
/// SDF distances, refraction vectors, and exact gradients without 8-bit PNG quantization.
///
/// Set `includeZeroKitCoreHelpers: true` to invoke ZeroKit's live canonical `ZeroKitShaderSource.source`
/// helpers (`appleSupercircleSDF`, `appleRefractionOffset`, `appleApplyGlassMatrix`, `appleVibrantRimColor`,
/// `evalLiquidFieldSDF`, etc.) directly on the Apple Silicon GPU.
public final class ShaderProbe {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue

    private static let probeVertexMSL = """
    struct _ZKProbeVertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex _ZKProbeVertexOut _zkProbeFullscreenVertex(uint vid [[vertex_id]]) {
        constexpr float2 kPos[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        constexpr float2 kUV[3] = {
            float2(0.0, 1.0),
            float2(2.0, 1.0),
            float2(0.0, -1.0)
        };
        _ZKProbeVertexOut out;
        out.position = float4(kPos[vid], 0.0, 1.0);
        out.uv = kUV[vid];
        return out;
    }
    """

    public init(device: MTLDevice? = MTLCreateSystemDefaultDevice()) throws {
        guard let dev = device else { throw ShaderProbeError.noMetalDevice }
        guard let queue = dev.makeCommandQueue() else { throw ShaderProbeError.commandQueueCreationFailed }
        self.device = dev
        self.commandQueue = queue
    }

    /// Evaluates a full MSL fragment function into an offscreen `width × height` `.rgba32Float` texture
    /// and returns row-major `[SIMD4<Float>]` (`count == width * height`).
    ///
    /// Your fragment function receives `[[stage_in]]` with `float4 position [[position]]; float2 uv;`
    /// (named `_ZKProbeVertexOut` or any compatible struct with `[[position]]` + `float2 uv`) and optional
    /// explicit `Uniforms` at `[[buffer(0)]]`.
    public func evaluate<Uniforms>(
        mslSource: String,
        fragmentFunction: String = "probeFragment",
        width: Int = 16,
        height: Int = 1,
        uniforms: Uniforms? = nil,
        textures: [MTLTexture] = [],
        includeZeroKitCoreHelpers: Bool = false
    ) throws -> [SIMD4<Float>] {
        let w = max(1, width)
        let h = max(1, height)

        var fullSource = ""
        if includeZeroKitCoreHelpers {
            fullSource += ZeroKitShaderSource.sharedHeaderAndMath
            fullSource += "\n\n"
        } else {
            fullSource += "#include <metal_stdlib>\nusing namespace metal;\n\n"
        }
        fullSource += Self.probeVertexMSL
        fullSource += "\n\n"
        fullSource += mslSource

        let library: MTLLibrary
        do {
            let opts = MTLCompileOptions()
            opts.fastMathEnabled = false // Exact IEEE-754 math for deterministic numerical verification
            library = try device.makeLibrary(source: fullSource, options: opts)
        } catch {
            throw ShaderProbeError.libraryCompilationFailed(error.localizedDescription)
        }

        guard let vFn = library.makeFunction(name: "_zkProbeFullscreenVertex") else {
            throw ShaderProbeError.missingFunction("_zkProbeFullscreenVertex")
        }
        guard let fFn = library.makeFunction(name: fragmentFunction) else {
            throw ShaderProbeError.missingFunction(fragmentFunction)
        }

        let pDesc = MTLRenderPipelineDescriptor()
        pDesc.vertexFunction = vFn
        pDesc.fragmentFunction = fFn
        pDesc.colorAttachments[0].pixelFormat = .rgba32Float
        let pso: MTLRenderPipelineState
        do {
            pso = try device.makeRenderPipelineState(descriptor: pDesc)
        } catch {
            throw ShaderProbeError.pipelineCreationFailed(error.localizedDescription)
        }

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba32Float,
            width: w,
            height: h,
            mipmapped: false
        )
        texDesc.usage = [.renderTarget, .shaderRead]
        texDesc.storageMode = device.zkCPUAccessibleTextureStorageMode
        guard let tex = device.makeTexture(descriptor: texDesc) else {
            throw ShaderProbeError.textureCreationFailed
        }

        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw ShaderProbeError.commandBufferFailed
        }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = tex
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].storeAction = .store
        rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)

        guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rp) else {
            throw ShaderProbeError.commandBufferFailed
        }
        enc.setRenderPipelineState(pso)
        if var u = uniforms {
            let strideLen = MemoryLayout<Uniforms>.stride
            if strideLen > 0 {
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
        for (i, t) in textures.enumerated() {
            enc.setFragmentTexture(t, index: i)
        }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        #if os(macOS)
        if tex.storageMode == .managed, let blit = cmdBuf.makeBlitCommandEncoder() {
            blit.synchronize(resource: tex)
            blit.endEncoding()
        }
        #endif
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        guard cmdBuf.status == .completed else {
            throw ShaderProbeError.commandBufferFailed
        }

        var result = [SIMD4<Float>](repeating: .zero, count: w * h)
        let bytesPerRow = w * MemoryLayout<SIMD4<Float>>.stride
        result.withUnsafeMutableBytes { ptr in
            if let base = ptr.baseAddress {
                tex.getBytes(base, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            }
        }
        return result
    }

    /// Convenience overload with no uniforms struct.
    public func evaluate(
        mslSource: String,
        fragmentFunction: String = "probeFragment",
        width: Int = 16,
        height: Int = 1,
        textures: [MTLTexture] = [],
        includeZeroKitCoreHelpers: Bool = false
    ) throws -> [SIMD4<Float>] {
        let none: UInt8? = nil
        return try evaluate(
            mslSource: mslSource,
            fragmentFunction: fragmentFunction,
            width: width,
            height: height,
            uniforms: none,
            textures: textures,
            includeZeroKitCoreHelpers: includeZeroKitCoreHelpers
        )
    }

    /// Evaluates a 1D MSL body across `sampleCount` samples (`uint idx`, `float u` in `[0, 1]`, `float2 uv`),
    /// returning one exact `SIMD4<Float>` per sample.
    ///
    /// Example:
    /// ```swift
    /// let out = try probe.evaluate1D(sampleCount: 4, includeZeroKitCoreHelpers: true) {
    ///     """
    ///     float2 p = float2(float(idx) * 10.0, 0.0);
    ///     float3 sdf = appleSupercircleSDF(p, float2(20.0, 20.0), 8.0);
    ///     return float4(sdf, 1.0);
    ///     """
    /// }
    /// ```
    public func evaluate1D(
        sampleCount: Int,
        includeZeroKitCoreHelpers: Bool = true,
        mslBody: () -> String
    ) throws -> [SIMD4<Float>] {
        let count = max(1, sampleCount)
        let denom = max(1, count - 1)
        let src = """
        fragment float4 probeFragment(_ZKProbeVertexOut in [[stage_in]]) {
            uint idx = uint(floor(in.position.x));
            float u = float(idx) / float(\(denom));
            float2 uv = in.uv;
            (void)u;
            (void)uv;
            \(mslBody())
        }
        """
        return try evaluate(
            mslSource: src,
            fragmentFunction: "probeFragment",
            width: count,
            height: 1,
            includeZeroKitCoreHelpers: includeZeroKitCoreHelpers
        )
    }

    /// Returns the maximum absolute per-channel error between `actual` and `expected`.
    public static func maxAbsDiff(_ actual: SIMD4<Float>, _ expected: SIMD4<Float>) -> Float {
        let d = abs(actual - expected)
        return max(max(d.x, d.y), max(d.z, d.w))
    }

    /// Throws a descriptive `ShaderProbeError.assertionFailed` if any channel in `actual` or `expected`
    /// is non-finite, `tolerance` is negative/non-finite, or any channel differs by more than `tolerance`.
    public static func assertClose(
        _ actual: SIMD4<Float>,
        expected: SIMD4<Float>,
        tolerance: Float = 1e-4,
        label: String = "probe"
    ) throws {
        guard tolerance.isFinite && tolerance >= 0 else {
            throw ShaderProbeError.assertionFailed("\(label): invalid tolerance \(tolerance)")
        }
        guard expected.x.isFinite && expected.y.isFinite && expected.z.isFinite && expected.w.isFinite else {
            throw ShaderProbeError.assertionFailed("\(label): non-finite expected reference \(expected)")
        }
        guard actual.x.isFinite && actual.y.isFinite && actual.z.isFinite && actual.w.isFinite else {
            throw ShaderProbeError.assertionFailed("\(label): non-finite GPU output \(actual)")
        }
        let err = maxAbsDiff(actual, expected)
        if err > tolerance || !err.isFinite {
            throw ShaderProbeError.assertionFailed(
                "\(label): expected \(expected), got \(actual) (maxAbsDiff=\(err) > tolerance=\(tolerance))"
            )
        }
    }
}
#endif
