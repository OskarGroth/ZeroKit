import Foundation
import Metal

/// Errors thrown when compiling or executing a `ZeroKitComputeKernel` or allocating a `ZeroKitStorageBuffer`.
/// Compatibility aliases for `ComputeError`, `StorageBuffer`, and `ComputeKernel`.
public typealias ZeroKitComputeError = ComputeError
public typealias ZeroKitStorageBuffer<Element: BitwiseCopyable> = StorageBuffer<Element>
public typealias ZeroKitComputeKernel = ComputeKernel

public enum ComputeError: Error, CustomStringConvertible {
    case allocationFailed(String)
    case libraryCompilationFailed(String)
    case missingKernelFunction(String)
    case pipelineCreationFailed(String)
    case executionFailed

    public var description: String {
        switch self {
        case .allocationFailed(let msg): return "ZeroKitCompute allocation failed: \(msg)"
        case .libraryCompilationFailed(let msg): return "ZeroKitCompute MSL compile error:\n\(msg)"
        case .missingKernelFunction(let fn): return "ZeroKitCompute kernel function '\(fn)' not found."
        case .pipelineCreationFailed(let msg): return "ZeroKitCompute pipeline error: \(msg)"
        case .executionFailed: return "ZeroKitCompute command buffer execution failed."
        }
    }
}

/// Typed unified-memory (`.storageModeShared`) Metal GPU storage buffer for `ZeroKitComputeKernel`
/// and custom `ZeroKitShaderEffect` / render passes (zero-copy CPU↔GPU access on Apple Silicon).
///
/// `Element` must be `BitwiseCopyable` (plain GPU data such as `Float`, `SIMD4<Float>`, or POD structs)
/// to prevent ARC-managed Swift references from being written into raw GPU memory.
public final class StorageBuffer<Element: BitwiseCopyable> {
    public let buffer: MTLBuffer
    public let count: Int

    public init(device: MTLDevice, count: Int, repeating value: Element) throws {
        guard count >= 0 else {
            throw ZeroKitComputeError.allocationFailed("Negative element count (\(count)) is not allowed")
        }
        let stride = MemoryLayout<Element>.stride
        guard stride > 0 else {
            throw ZeroKitComputeError.allocationFailed("Zero-sized Element stride is not supported")
        }
        let allocCount = max(1, count)
        let (byteLength, overflow) = allocCount.multipliedReportingOverflow(by: stride)
        guard !overflow, byteLength > 0, byteLength <= device.maxBufferLength else {
            throw ZeroKitComputeError.allocationFailed("Requested \(count) elements exceeds device.maxBufferLength (\(device.maxBufferLength))")
        }
        guard let buf = device.makeBuffer(length: byteLength, options: .storageModeShared) else {
            throw ZeroKitComputeError.allocationFailed("Failed to allocate \(byteLength)-byte storage buffer")
        }
        self.buffer = buf
        self.count = count
        if count > 0 {
            let ptr = buf.contents().bindMemory(to: Element.self, capacity: count)
            for i in 0..<count {
                ptr[i] = value
            }
        }
    }

    public init(device: MTLDevice, elements: [Element]) throws {
        let stride = MemoryLayout<Element>.stride
        guard stride > 0 else {
            throw ZeroKitComputeError.allocationFailed("Zero-sized Element stride is not supported")
        }
        let allocCount = max(1, elements.count)
        let (byteLength, overflow) = allocCount.multipliedReportingOverflow(by: stride)
        guard !overflow, byteLength > 0, byteLength <= device.maxBufferLength else {
            throw ZeroKitComputeError.allocationFailed("Requested \(elements.count) elements exceeds device.maxBufferLength (\(device.maxBufferLength))")
        }
        guard let buf = device.makeBuffer(length: byteLength, options: .storageModeShared) else {
            throw ZeroKitComputeError.allocationFailed("Failed to allocate \(byteLength)-byte storage buffer")
        }
        self.buffer = buf
        self.count = elements.count
        if !elements.isEmpty {
            let ptr = buf.contents().bindMemory(to: Element.self, capacity: elements.count)
            for i in 0..<elements.count {
                ptr[i] = elements[i]
            }
        }
    }

    public subscript(index: Int) -> Element {
        get {
            precondition(index >= 0 && index < count, "ZeroKitStorageBuffer index \(index) out of bounds (0..<\(count))")
            return buffer.contents().bindMemory(to: Element.self, capacity: count)[index]
        }
        set {
            precondition(index >= 0 && index < count, "ZeroKitStorageBuffer index \(index) out of bounds (0..<\(count))")
            buffer.contents().bindMemory(to: Element.self, capacity: count)[index] = newValue
        }
    }

    /// Copies all elements into a Swift `Array` (safe to read after GPU command buffer completes).
    public func snapshot() -> [Element] {
        guard count > 0 else { return [] }
        let ptr = buffer.contents().bindMemory(to: Element.self, capacity: count)
        return Array(UnsafeBufferPointer(start: ptr, count: count))
    }

    /// Overwrites up to `min(count, elements.count)` elements in place.
    public func write(_ elements: [Element]) {
        let n = min(count, elements.count)
        guard n > 0 else { return }
        let ptr = buffer.contents().bindMemory(to: Element.self, capacity: count)
        for i in 0..<n {
            ptr[i] = elements[i]
        }
    }
}

/// Explicit, zero-boilerplate Metal GPU compute shader dispatcher (`MTLComputePipelineState`).
///
/// Designed for both in-frame simulations inside `CompositorRenderHooks` (e.g. 50,000-particle physics,
/// real-time audio FFT, fluid/reaction-diffusion textures refracted by Liquid Glass) AND deterministic
/// synchronous GPU compute unit tests (`runSync1D` / `runSync2D`).
///
/// Buffer binding convention is 100% explicit:
/// - `buffers[0 ..< buffers.count]` bind at `[[buffer(0)]] ... [[buffer(N-1)]]`
/// - Optional `uniforms` binds at `[[buffer(uniformBufferIndex ?? buffers.count)]]`
/// - `textures[0 ..< textures.count]` bind at `[[texture(0)]] ... [[texture(M-1)]]`
public final class ComputeKernel {
    public let device: MTLDevice
    public let kernelFunctionName: String
    public let pipelineState: MTLComputePipelineState

    public init(
        device: MTLDevice,
        mslSource: String,
        kernelFunction: String,
        includeZeroKitCoreHelpers: Bool = false,
        binaryArchive: MTLBinaryArchive? = nil,
        strictBinaryArchive: Bool = false
    ) throws {
        self.device = device
        self.kernelFunctionName = kernelFunction

        var fullSource = ""
        if includeZeroKitCoreHelpers {
            fullSource += ZeroKitShaderSource.source
            fullSource += "\n\n"
        } else {
            fullSource += "#include <metal_stdlib>\nusing namespace metal;\n\n"
        }
        fullSource += mslSource

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: fullSource, options: nil)
        } catch {
            throw ZeroKitComputeError.libraryCompilationFailed(error.localizedDescription)
        }
        self.pipelineState = try Self.makePipelineState(
            device: device,
            library: library,
            kernelFunction: kernelFunction,
            binaryArchive: binaryArchive,
            strictBinaryArchive: strictBinaryArchive
        )
    }

    /// Zero-runtime-compile initializer binding a precompiled `MTLLibrary` compute kernel function
    /// with optional `MTLBinaryArchive` PSO lookup. When `strictBinaryArchive` is `true`, archive
    /// misses throw instead of compiling at runtime.
    public init(
        device: MTLDevice,
        library: MTLLibrary,
        kernelFunction: String,
        binaryArchive: MTLBinaryArchive? = nil,
        strictBinaryArchive: Bool = false
    ) throws {
        self.device = device
        self.kernelFunctionName = kernelFunction
        self.pipelineState = try Self.makePipelineState(
            device: device,
            library: library,
            kernelFunction: kernelFunction,
            binaryArchive: binaryArchive,
            strictBinaryArchive: strictBinaryArchive
        )
    }

    private static func makePipelineState(
        device: MTLDevice,
        library: MTLLibrary,
        kernelFunction: String,
        binaryArchive: MTLBinaryArchive?,
        strictBinaryArchive: Bool
    ) throws -> MTLComputePipelineState {
        guard let fn = library.makeFunction(name: kernelFunction) else {
            throw ZeroKitComputeError.missingKernelFunction(kernelFunction)
        }
        if let archive = binaryArchive {
            let desc = MTLComputePipelineDescriptor()
            desc.computeFunction = fn
            desc.binaryArchives = [archive]
            do {
                return try device.makeComputePipelineState(descriptor: desc, options: [.failOnBinaryArchiveMiss], reflection: nil)
            } catch let archiveErr {
                if strictBinaryArchive {
                    throw ZeroKitComputeError.pipelineCreationFailed("Strict binary archive miss: \(archiveErr.localizedDescription)")
                }
            }
        }
        do {
            return try device.makeComputePipelineState(function: fn)
        } catch {
            throw ZeroKitComputeError.pipelineCreationFailed(error.localizedDescription)
        }
    }

    /// Largest positive divisor `d <= maxGroup` of `dimension`, guaranteeing exact non-overflowing
    /// `groups * d == dimension` on non-Apple4 GPUs where `dispatchThreads` is unavailable.
    private static func exactDividingGroupSize(dimension: Int, maxGroup: Int) -> Int {
        guard dimension > 0, maxGroup > 0 else { return 1 }
        if dimension <= maxGroup { return dimension }
        var d = min(dimension, maxGroup)
        while d > 1 {
            if dimension % d == 0 { return d }
            d -= 1
        }
        return 1
    }

    private func bindArguments<Uniforms: BitwiseCopyable>(
        commandBuffer: MTLCommandBuffer,
        encoder: MTLComputeCommandEncoder,
        buffers: [MTLBuffer],
        uniforms: Uniforms?,
        uniformBufferIndex: Int?,
        textures: [MTLTexture]
    ) -> Bool {
        for (i, buf) in buffers.enumerated() {
            encoder.setBuffer(buf, offset: 0, index: i)
        }
        if var u = uniforms {
            let uIdx = uniformBufferIndex ?? buffers.count
            let strideLen = MemoryLayout<Uniforms>.stride
            if strideLen > 0 {
                // Zero-initialized stride-sized staging buffer copying only valid `raw.count` (size) bytes
                // prevents out-of-bounds reads whenever `MemoryLayout<Uniforms>.size < stride`.
                let byteLen = max(strideLen, MemoryLayout<Uniforms>.size)
                var staging = [UInt8](repeating: 0, count: byteLen)
                withUnsafeBytes(of: &u) { raw in
                    guard let src = raw.baseAddress else { return }
                    staging.withUnsafeMutableBytes { dst in
                        if let dstBase = dst.baseAddress {
                            dstBase.copyMemory(from: src, byteCount: raw.count)
                        }
                    }
                }
                var bound = false
                staging.withUnsafeBytes { bufRaw in
                    guard let base = bufRaw.baseAddress else { return }
                    if staging.count <= 4096 {
                        encoder.setBytes(base, length: staging.count, index: uIdx)
                        bound = true
                    } else if staging.count <= device.maxBufferLength,
                              let buf = device.makeBuffer(bytes: base, length: staging.count, options: .storageModeShared) {
                        encoder.setBuffer(buf, offset: 0, index: uIdx)
                        if !commandBuffer.retainedReferences {
                            commandBuffer.addCompletedHandler { _ in _ = buf }
                        }
                        bound = true
                    }
                }
                if !bound { return false }
            }
        }
        for (i, tex) in textures.enumerated() {
            encoder.setTexture(tex, index: i)
        }
        return true
    }

    /// Encodes a 1D GPU compute dispatch of `count` threads into `commandBuffer`.
    @discardableResult
    public func dispatch1D<Uniforms: BitwiseCopyable>(
        commandBuffer: MTLCommandBuffer,
        count: Int,
        buffers: [MTLBuffer] = [],
        uniforms: Uniforms,
        uniformBufferIndex: Int? = nil,
        textures: [MTLTexture] = []
    ) -> Bool {
        dispatch1DOptional(
            commandBuffer: commandBuffer,
            count: count,
            buffers: buffers,
            uniforms: Optional.some(uniforms),
            uniformBufferIndex: uniformBufferIndex,
            textures: textures
        )
    }

    /// Encodes a 1D GPU compute dispatch without uniforms.
    @discardableResult
    public func dispatch1D(
        commandBuffer: MTLCommandBuffer,
        count: Int,
        buffers: [MTLBuffer] = [],
        textures: [MTLTexture] = []
    ) -> Bool {
        let none: UInt8? = nil
        return dispatch1DOptional(
            commandBuffer: commandBuffer,
            count: count,
            buffers: buffers,
            uniforms: none,
            uniformBufferIndex: nil,
            textures: textures
        )
    }

    private func dispatch1DOptional<Uniforms: BitwiseCopyable>(
        commandBuffer: MTLCommandBuffer,
        count: Int,
        buffers: [MTLBuffer],
        uniforms: Uniforms?,
        uniformBufferIndex: Int?,
        textures: [MTLTexture]
    ) -> Bool {
        guard count > 0, count <= Int(UInt32.max),
              let enc = commandBuffer.makeComputeCommandEncoder() else { return false }
        enc.setComputePipelineState(pipelineState)
        guard bindArguments(
            commandBuffer: commandBuffer,
            encoder: enc,
            buffers: buffers,
            uniforms: uniforms,
            uniformBufferIndex: uniformBufferIndex,
            textures: textures
        ) else {
            enc.endEncoding()
            return false
        }
        let maxTG = max(1, pipelineState.maxTotalThreadsPerThreadgroup)
        if device.supportsFamily(.apple4) {
            let tgW = max(1, min(count, maxTG))
            enc.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: tgW, height: 1, depth: 1))
        } else {
            let tgW = Self.exactDividingGroupSize(dimension: count, maxGroup: maxTG)
            let groups = count / tgW
            enc.dispatchThreadgroups(MTLSize(width: groups, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: tgW, height: 1, depth: 1))
        }
        enc.endEncoding()
        return true
    }

    /// Encodes a 2D GPU compute dispatch of `width × height` threads into `commandBuffer`.
    @discardableResult
    public func dispatch2D<Uniforms: BitwiseCopyable>(
        commandBuffer: MTLCommandBuffer,
        width: Int,
        height: Int,
        buffers: [MTLBuffer] = [],
        uniforms: Uniforms,
        uniformBufferIndex: Int? = nil,
        textures: [MTLTexture] = []
    ) -> Bool {
        dispatch2DOptional(
            commandBuffer: commandBuffer,
            width: width,
            height: height,
            buffers: buffers,
            uniforms: Optional.some(uniforms),
            uniformBufferIndex: uniformBufferIndex,
            textures: textures
        )
    }

    /// Encodes a 2D GPU compute dispatch without uniforms.
    @discardableResult
    public func dispatch2D(
        commandBuffer: MTLCommandBuffer,
        width: Int,
        height: Int,
        buffers: [MTLBuffer] = [],
        textures: [MTLTexture] = []
    ) -> Bool {
        let none: UInt8? = nil
        return dispatch2DOptional(
            commandBuffer: commandBuffer,
            width: width,
            height: height,
            buffers: buffers,
            uniforms: none,
            uniformBufferIndex: nil,
            textures: textures
        )
    }

    private func dispatch2DOptional<Uniforms: BitwiseCopyable>(
        commandBuffer: MTLCommandBuffer,
        width: Int,
        height: Int,
        buffers: [MTLBuffer],
        uniforms: Uniforms?,
        uniformBufferIndex: Int?,
        textures: [MTLTexture]
    ) -> Bool {
        guard width > 0, height > 0, width <= Int(UInt32.max), height <= Int(UInt32.max),
              let enc = commandBuffer.makeComputeCommandEncoder() else { return false }
        enc.setComputePipelineState(pipelineState)
        guard bindArguments(
            commandBuffer: commandBuffer,
            encoder: enc,
            buffers: buffers,
            uniforms: uniforms,
            uniformBufferIndex: uniformBufferIndex,
            textures: textures
        ) else {
            enc.endEncoding()
            return false
        }
        let maxW = max(1, min(width, pipelineState.threadExecutionWidth))
        let maxTotal = max(1, pipelineState.maxTotalThreadsPerThreadgroup)
        if device.supportsFamily(.apple4) {
            let h = max(1, min(height, max(1, maxTotal / maxW)))
            enc.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: maxW, height: h, depth: 1))
        } else {
            let w = Self.exactDividingGroupSize(dimension: width, maxGroup: maxW)
            let h = Self.exactDividingGroupSize(dimension: height, maxGroup: max(1, maxTotal / w))
            enc.dispatchThreadgroups(MTLSize(width: width / w, height: height / h, depth: 1), threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
        }
        enc.endEncoding()
        return true
    }

    /// Executes a synchronous 1D GPU compute pass and waits for completion (ideal for XCTest & one-shot GPU compute).
    public func runSync1D<Uniforms: BitwiseCopyable>(
        commandQueue: MTLCommandQueue,
        count: Int,
        buffers: [MTLBuffer] = [],
        uniforms: Uniforms,
        uniformBufferIndex: Int? = nil,
        textures: [MTLTexture] = []
    ) throws {
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw ZeroKitComputeError.executionFailed
        }
        guard dispatch1D(
            commandBuffer: cmdBuf,
            count: count,
            buffers: buffers,
            uniforms: uniforms,
            uniformBufferIndex: uniformBufferIndex,
            textures: textures
        ) else {
            throw ZeroKitComputeError.executionFailed
        }
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        guard cmdBuf.status == .completed else {
            throw ZeroKitComputeError.executionFailed
        }
    }

    /// Executes a synchronous 1D GPU compute pass without uniforms.
    public func runSync1D(
        commandQueue: MTLCommandQueue,
        count: Int,
        buffers: [MTLBuffer] = [],
        textures: [MTLTexture] = []
    ) throws {
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw ZeroKitComputeError.executionFailed
        }
        guard dispatch1D(
            commandBuffer: cmdBuf,
            count: count,
            buffers: buffers,
            textures: textures
        ) else {
            throw ZeroKitComputeError.executionFailed
        }
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        guard cmdBuf.status == .completed else {
            throw ZeroKitComputeError.executionFailed
        }
    }

    /// Executes a synchronous 2D GPU compute pass and waits for completion.
    public func runSync2D<Uniforms: BitwiseCopyable>(
        commandQueue: MTLCommandQueue,
        width: Int,
        height: Int,
        buffers: [MTLBuffer] = [],
        uniforms: Uniforms,
        uniformBufferIndex: Int? = nil,
        textures: [MTLTexture] = []
    ) throws {
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw ZeroKitComputeError.executionFailed
        }
        guard dispatch2D(
            commandBuffer: cmdBuf,
            width: width,
            height: height,
            buffers: buffers,
            uniforms: uniforms,
            uniformBufferIndex: uniformBufferIndex,
            textures: textures
        ) else {
            throw ZeroKitComputeError.executionFailed
        }
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        guard cmdBuf.status == .completed else {
            throw ZeroKitComputeError.executionFailed
        }
    }

    /// Executes a synchronous 2D GPU compute pass without uniforms.
    public func runSync2D(
        commandQueue: MTLCommandQueue,
        width: Int,
        height: Int,
        buffers: [MTLBuffer] = [],
        textures: [MTLTexture] = []
    ) throws {
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw ZeroKitComputeError.executionFailed
        }
        guard dispatch2D(
            commandBuffer: cmdBuf,
            width: width,
            height: height,
            buffers: buffers,
            textures: textures
        ) else {
            throw ZeroKitComputeError.executionFailed
        }
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        guard cmdBuf.status == .completed else {
            throw ZeroKitComputeError.executionFailed
        }
    }
}
