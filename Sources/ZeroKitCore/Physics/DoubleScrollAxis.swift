import Darwin
import Foundation

/// Read-only POSIX `mmap` wrapper with deterministic `munmap` on `deinit`.
/// Keeps huge read-only files off the Swift heap as clean evictable file-backed pages.
public final class MMapReadOnlyBuffer: @unchecked Sendable {
    public let baseAddress: UnsafePointer<UInt8>
    public let byteCount: Int
    public let fileURL: URL

    public init?(url: URL) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0 else { return nil }
        let size = Int(st.st_size)
        guard size > 0 else { return nil }

        let ptr = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0)
        guard let mapped = ptr, mapped != MAP_FAILED else { return nil }
        self.baseAddress = UnsafePointer(mapped.assumingMemoryBound(to: UInt8.self))
        self.byteCount = size
        self.fileURL = url
    }

    deinit {
        munmap(UnsafeMutableRawPointer(mutating: baseAddress), byteCount)
    }
}

/// High-precision `Double` scroll axis for 60M+ pt documents where `Float` ULP (>= 4 pt) would
/// drop 1 pt drags and prevent overscroll rubber-band springs from settling to `0 Hz Idle`.
public struct DoubleScrollAxis: Sendable {
    public var offset: Double = 0
    public var velocity: Double = 0
    public var contentExtent: Double = 0
    public var viewportExtent: Double = 0
    public var isGestureActive: Bool = false

    public var maxOffset: Double { max(0, contentExtent - viewportExtent) }
    /// Bound rubber-band overscroll relative to viewport height so compact landscape viewports never blank on hard flicks!
    public var maxOverscroll: Double { min(120.0, max(24.0, viewportExtent * 0.42)) }

    public init() {}

    public mutating func updateExtents(content: Double, viewport: Double) {
        contentExtent = max(0, content)
        viewportExtent = max(1, viewport)
        if !isGestureActive && abs(velocity) < 0.01 {
            offset = max(0, min(maxOffset, offset))
        }
    }

    public mutating func snapTo(_ target: Double) {
        offset = max(0, min(maxOffset, target))
        velocity = 0
        isGestureActive = false
    }

    public mutating func applyDelta(_ delta: Double, isGestureBegan: Bool, isGestureEnded: Bool) {
        if isGestureBegan {
            isGestureActive = true
            velocity = 0
        }
        if abs(delta) > 0 {
            let maxO = maxOffset
            if offset < 0 || offset > maxO {
                offset += delta * 0.42
            } else {
                offset += delta
            }
            let over = maxOverscroll
            offset = max(-over, min(maxO + over, offset))
        }
        if isGestureEnded {
            isGestureActive = false
        }
    }

    /// Advances inertial deceleration and boundary rubber-band snapback in `Double` precision.
    /// Returns `false` cleanly when settled so `CADisplayLink` suspends to `0 Hz Idle`.
    @discardableResult
    public mutating func step(dt rawDt: Float) -> Bool {
        let dt = Double(max(1.0 / 240.0, min(1.0 / 20.0, rawDt)))
        if isGestureActive { return false }

        let maxO = maxOffset
        let over = maxOverscroll
        if offset < 0 || offset > maxO {
            offset = max(-over, min(maxO + over, offset))
            let target = offset < 0 ? 0.0 : maxO
            let x0 = offset - target
            let v0 = velocity
            // Analytical closed-form critically damped spring: unconditionally stable at 20/30/60/120 Hz!
            let omega = 2.0 * Double.pi / 0.24
            let decay = exp(-omega * dt)
            let c2 = v0 + omega * x0
            let x1 = (x0 + c2 * dt) * decay
            let v1 = (v0 - omega * c2 * dt) * decay
            // Stop outward-boundary recovery the instant it reaches or crosses target (never launches inertial scroll!)
            if (x0 > 0 && x1 <= 0) || (x0 < 0 && x1 >= 0) || (abs(x1) < 0.08 && abs(v1) < 1.2) {
                offset = target
                velocity = 0
                return false
            }
            offset = max(-over, min(maxO + over, target + x1))
            velocity = v1
            return true
        }

        if abs(velocity) > 0.5 {
            offset += velocity * dt
            // Apple UIScrollView deceleration curve (~0.998 per ms -> exp(-2.85 * dt))
            velocity *= exp(-2.85 * dt)
            if offset < 0 || offset > maxO {
                offset = max(-over, min(maxO + over, offset))
                velocity *= 0.35
                if offset <= -over || offset >= maxO + over {
                    velocity = 0
                }
            }
            if abs(velocity) <= 1.2 && offset >= 0 && offset <= maxO {
                velocity = 0
                return false
            }
            return true
        }

        velocity = 0
        return false
    }
}
