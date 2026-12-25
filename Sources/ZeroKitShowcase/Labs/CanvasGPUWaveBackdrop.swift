import CoreGraphics
import Foundation
import Metal
import ZeroKitCore
import simd

/// Live 120 Hz Metal GPU compute wave/caustic backdrop for the Infinite Canvas lab.
///
/// Demonstrates `ZeroKitComputeKernel` (2D compute shader writing a `.rgba16Float` field texture)
/// paired with `ZeroKitShaderEffect` (explicit full-bleed fragment pass) inside `CompositorRenderHooks.background`,
/// refracted in real time through the Canvas's floating Liquid Glass cards and toolbars.
///
/// Resources are keyed by `device.registryID` so reattaching a controller to a different `MTLDevice`
/// rebuilds cleanly, and `warmUp(device:)` precompiles pipelines outside frame encoding (0 frame-1 hitch).
@MainActor
public final class CanvasGPUWaveBackdrop {
    private struct WaveUniforms: BitwiseCopyable {
        var time: Float
        var isLight: Float
        var camX: Float
        var camY: Float
        var zoom: Float
        var _pad0: Float = 0
        var _pad1: Float = 0
        var _pad2: Float = 0
    }

    private var cachedDeviceID: UInt64?
    private var computeKernel: ZeroKitComputeKernel?
    private var blitEffect: ZeroKitShaderEffect?
    private var fieldTexture: MTLTexture?

    public var time: Float = 0

    /// True once Metal compute + blit pipelines and field texture are compiled and ready for `device`.
    public func isReady(for device: MTLDevice?) -> Bool {
        guard let dev = device, cachedDeviceID == dev.registryID else { return false }
        return computeKernel != nil && blitEffect != nil && fieldTexture != nil
    }

    public init() {}

    /// Precompiles compute & fragment pipelines for `device` outside frame encoding (eliminates frame-1 spike).
    @discardableResult
    public func warmUp(device: MTLDevice) -> Bool {
        if cachedDeviceID == device.registryID,
           computeKernel != nil, blitEffect != nil, fieldTexture != nil {
            return true
        }
        cachedDeviceID = device.registryID
        computeKernel = nil
        blitEffect = nil
        fieldTexture = nil

        let computeMSL = """
        struct WaveUniforms {
            float time;
            float isLight;
            float camX;
            float camY;
            float zoom;
            float _pad0;
            float _pad1;
            float _pad2;
        };

        kernel void canvasWaveField(
            texture2d<float, access::write> outTex [[texture(0)]],
            constant WaveUniforms& u [[buffer(0)]],
            uint2 gid [[thread_position_in_grid]]
        ) {
            uint w = outTex.get_width();
            uint h = outTex.get_height();
            if (gid.x >= w || gid.y >= h) return;

            float2 uv = (float2(gid) + 0.5) / float2(max(1u, w), max(1u, h));
            float2 world = (uv - 0.5) * float2(3.6, 2.2) / max(0.35, min(2.5, u.zoom))
                         + float2(u.camX, u.camY) * 0.0014;
            float t = u.time * 0.65;

            float w1 = sin(world.x * 2.4 + t * 1.15) * cos(world.y * 2.1 - t * 0.85);
            float w2 = sin((world.x + world.y) * 3.1 - t * 1.40) * 0.55;
            float w3 = cos(length(world - float2(sin(t * 0.5), cos(t * 0.4))) * 4.2 - t * 1.8) * 0.45;
            float field = clamp((w1 + w2 + w3) * 0.32 + 0.5, 0.0, 1.0);
            float caustic = pow(clamp(0.5 + 0.5 * sin(world.x * 5.0 - world.y * 4.0 + t * 2.0 + w1 * 2.2), 0.0, 1.0), 3.0);

            float3 col;
            if (u.isLight > 0.5) {
                float3 cA = float3(0.89, 0.94, 0.99);
                float3 cB = float3(0.95, 0.90, 0.99);
                float3 cC = float3(0.85, 0.97, 0.94);
                col = mix(mix(cA, cB, field), cC, caustic * 0.55);
            } else {
                float3 cA = float3(0.055, 0.075, 0.135);
                float3 cB = float3(0.145, 0.085, 0.225);
                float3 cC = float3(0.065, 0.215, 0.275);
                col = mix(mix(cA, cB, field), cC, caustic * 0.65);
                col += float3(0.24, 0.14, 0.36) * caustic * 0.28;
            }
            outTex.write(float4(col, 1.0), gid);
        }
        """

        let blitMSL = """
        fragment float4 canvasWaveBlit(
            ZeroKitEffectVertexOut in [[stage_in]],
            texture2d<float> fieldTex [[texture(0)]]
        ) {
            constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
            return fieldTex.sample(s, in.uv);
        }
        """

        do {
            let k = try ZeroKitComputeKernel(device: device, mslSource: computeMSL, kernelFunction: "canvasWaveField")
            let b = try ZeroKitShaderEffect(device: device, mslSource: blitMSL, fragmentFunction: "canvasWaveBlit", blendMode: .opaque)
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 256, height: 160, mipmapped: false)
            desc.usage = [.shaderWrite, .shaderRead]
            desc.storageMode = .private
            guard let tex = device.makeTexture(descriptor: desc) else { return false }
            self.computeKernel = k
            self.blitEffect = b
            self.fieldTexture = tex
            return true
        } catch {
            return false
        }
    }

    public func encode(
        into pass: CompositorPassContext,
        isLightMode: Bool,
        cameraOrigin: CGPoint,
        cameraZoom: Float
    ) -> Int {
        let dev = pass.commandBuffer.device
        guard warmUp(device: dev),
              let kernel = computeKernel, let blit = blitEffect, let tex = fieldTexture else { return 0 }
        let u = WaveUniforms(
            time: time,
            isLight: isLightMode ? 1.0 : 0.0,
            camX: Float(cameraOrigin.x),
            camY: Float(cameraOrigin.y),
            zoom: cameraZoom
        )
        guard kernel.dispatch2D(commandBuffer: pass.commandBuffer, width: tex.width, height: tex.height, uniforms: u, textures: [tex]) else {
            return 0
        }
        return blit.encode(into: pass, textures: [tex])
    }
}
