import Darwin
import Foundation

/// Measurements of a process: what the host reports about itself and what the tools measure
/// from outside.
public enum ProcessMetrics {
    /// Physical footprint of this process in bytes (what Activity Monitor calls "Memory").
    public static func physicalFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    public struct Usage: Sendable, Equatable {
        /// User plus system CPU time consumed so far, in seconds.
        public var cpuSeconds: Double
        public var physicalFootprint: UInt64
        /// Times the process was woken from idle by a timer or an interrupt.
        public var idleWakeups: UInt64
    }

    /// Resource usage of any process of the same user. Nil when the process is gone.
    public static func usage(pid: Int32) -> Usage? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0 else { return nil }
        // The times are in Mach absolute time units, which are not nanoseconds on Apple silicon.
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = Double(info.ri_user_time + info.ri_system_time)
        let seconds = ticks * Double(timebase.numer) / Double(timebase.denom) / 1e9
        return Usage(cpuSeconds: seconds, physicalFootprint: info.ri_phys_footprint,
                     idleWakeups: info.ri_pkg_idle_wkups + info.ri_interrupt_wkups)
    }

    /// Monotonic seconds. This clock stops while the machine sleeps, which is what a frame timer
    /// and a scene clock want.
    public static func monotonicSeconds() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1e9
    }
}
