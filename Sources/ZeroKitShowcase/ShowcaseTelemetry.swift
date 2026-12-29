#if os(macOS)
import AppKit
import Darwin
import Foundation

/// Showcase-only process telemetry & AppKit view-hierarchy inspection helpers (kept out of `ZeroKitMac`).
public enum ProcessTelemetry {
    public static func memoryUsageMB() -> (rssMB: Double, footprintMB: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return (0, 0) }
        let rss = Double(info.resident_size) / (1024.0 * 1024.0)
        let foot = Double(info.phys_footprint) / (1024.0 * 1024.0)
        return (rss, foot)
    }

    @MainActor
    public static func totalWindowNSViewCount(for window: NSWindow?) -> Int {
        guard let root = window?.contentView else { return 1 }
        func countViews(_ v: NSView) -> Int {
            1 + v.subviews.reduce(0) { $0 + countViews($1) }
        }
        return countViews(root)
    }
}
#endif
