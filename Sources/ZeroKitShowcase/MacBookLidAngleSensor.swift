#if os(macOS)
import Foundation
import IOKit.hid

/// Zero-permission public `IOKit.hid` reader for the Apple MacBook Pro / MacBook Air lid-angle hinge sensor
/// (Vendor `0x05AC`, Product `0x8104`, HID Sensor page `0x0020`, Orientation usage `0x008A`).
/// Gracefully reports `isAvailable == false` on desktop Macs (Mac Studio, Mac mini, iMac).
@MainActor
public final class MacBookLidAngleSensor {
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var pollTimer: Timer?
    private var baselineAngleDeg: Double?
    private var lastAngleDeg: Double?

    public private(set) var isAvailable: Bool = false
    public private(set) var currentAngleDeg: Double? = nil
    public var onAngleChanged: ((_ angleDeg: Double, _ tiltX: Float, _ tiltY: Float) -> Void)?

    public init() {}

    deinit {
        // Safe cleanup if deallocated without explicit stop()
        pollTimer?.invalidate()
        if let dev = device {
            IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        if let mgr = manager {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
    }

    /// Probes the HID lid-angle sensor and starts lightweight 30 Hz polling if available on this Mac.
    @discardableResult
    public func start() -> Bool {
        if device != nil {
            startTimerIfNeeded()
            return true
        }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [[String: Any]] = [
            [
                kIOHIDVendorIDKey: 0x05AC,
                kIOHIDProductIDKey: 0x8104,
                kIOHIDDeviceUsagePageKey: 0x0020,
                kIOHIDDeviceUsageKey: 0x008A
            ],
            [
                kIOHIDDeviceUsagePageKey: 0x0020,
                kIOHIDDeviceUsageKey: 0x008A
            ]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(mgr, matching as CFArray)
        guard IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            return false
        }
        guard let devices = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>, !devices.isEmpty else {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            return false
        }

        for candidate in devices {
            guard IOHIDDeviceOpen(candidate, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
                continue
            }
            if let angle = Self.readAngleDeg(from: candidate) {
                self.manager = mgr
                self.device = candidate
                self.isAvailable = true
                self.currentAngleDeg = angle
                if self.baselineAngleDeg == nil {
                    self.baselineAngleDeg = angle
                }
                self.lastAngleDeg = angle
                emitTilt(for: angle)
                startTimerIfNeeded()
                return true
            }
            IOHIDDeviceClose(candidate, IOOptionBits(kIOHIDOptionsTypeNone))
        }

        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        isAvailable = false
        return false
    }

    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        if let dev = device {
            IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone))
            device = nil
        }
        if let mgr = manager {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            manager = nil
        }
    }

    /// Re-centers the tilt baseline to the MacBook's current screen angle.
    public func recenterBaseline() {
        if let deg = currentAngleDeg {
            baselineAngleDeg = deg
            emitTilt(for: deg)
        }
    }

    private func startTimerIfNeeded() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollOnce()
            }
        }
    }

    public func pollOnce() {
        guard let dev = device, let angle = Self.readAngleDeg(from: dev) else { return }
        currentAngleDeg = angle
        if baselineAngleDeg == nil {
            baselineAngleDeg = angle
        }
        if let prev = lastAngleDeg, abs(angle - prev) < 0.05 {
            return
        }
        lastAngleDeg = angle
        emitTilt(for: angle)
    }

    private func emitTilt(for angleDeg: Double) {
        let base = baselineAngleDeg ?? angleDeg
        // ±14° lid movement sweeps the full [-1, +1] metallic/holo ink shimmer range cleanly.
        let norm = max(-1.0, min(1.0, Float((angleDeg - base) / 14.0)))
        // Diagonal light vector so lid tilt smoothly glides sheen across bevels and sparkles.
        let tx = norm * 0.92
        let ty = norm * 0.68
        onAngleChanged?(angleDeg, tx, ty)
    }

    private static func readAngleDeg(from device: IOHIDDevice) -> Double? {
        var report = [UInt8](repeating: 0, count: 8)
        var length = report.count
        let kr = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 1, &report, &length)
        guard kr == kIOReturnSuccess, length >= 3 else { return nil }
        let raw = UInt16(report[1]) | (UInt16(report[2]) << 8)
        let deg = Double(raw)
        guard deg.isFinite, deg >= 0.0, deg <= 360.0 else { return nil }
        return deg
    }
}
#endif
