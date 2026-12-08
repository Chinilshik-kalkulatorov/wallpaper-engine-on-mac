import AgentCore
import AppKit
import Darwin

/// Finds the WebKit helper processes that work for this process and reads their resource figures.
///
/// WebKit starts its helpers through launchd, so they are not children of the agent, and the
/// public API of WKWebView does not name them. What is public is the name WebKit registers for
/// each helper with Launch Services: "<name of the application> Web Content", "... Networking",
/// "... Graphics and Media". A helper is taken for ours when it runs for the same user, its
/// executable is one of WebKit's XPC services, and that name starts with the name of this process.
/// Two applications with the same process name could not be told apart this way.
public enum WebKitProcesses {
    public static let attribution = "launch-services-name"

    /// A process told apart from a later one that gets the same pid: pid plus start time.
    public struct Identity: Hashable, Sendable {
        public let pid: pid_t
        /// Start time in microseconds since 1970.
        public let started: Int64
    }

    public static func current() -> [RendererProcess] {
        let ownName = ProcessInfo.processInfo.processName
        let now = Date().timeIntervalSince1970
        var found: [RendererProcess] = []
        for candidate in helpers() {
            guard isOurs(candidate.identity.pid, ownName: ownName) else { continue }
            let usage = resourceUsage(of: candidate.identity.pid)
            found.append(RendererProcess(role: candidate.role, pid: candidate.identity.pid, footprintBytes: usage.footprint,
                                         cpuSeconds: usage.cpu, ageSeconds: max(0, now - Double(candidate.identity.started) / 1_000_000),
                                         attribution: attribution))
        }
        return found.sorted { ($0.role, $0.pid) < ($1.role, $1.pid) }
    }

    /// Every WebKit web content process of this user, whoever it works for. Cheap enough to call
    /// before a web view is made: it reads no Launch Services name.
    public static func allWebContent() -> Set<Identity> {
        Set(helpers().filter { $0.role == "web-content" }.map(\.identity))
    }

    /// The web content processes that carry this process's Launch Services name.
    public static func ownWebContent() -> Set<Identity> {
        let ownName = ProcessInfo.processInfo.processName
        return Set(helpers().filter { $0.role == "web-content" && isOurs($0.identity.pid, ownName: ownName) }.map(\.identity))
    }

    /// The identity of a live WebKit web content process of this user with that pid, or nil.
    public static func webContent(pid: pid_t) -> Identity? {
        guard let helper = helper(pid: pid), helper.role == "web-content" else { return nil }
        return helper.identity
    }

    /// True while exactly that process (same pid, same start) is running.
    public static func isRunning(_ identity: Identity) -> Bool {
        webContent(pid: identity.pid) == identity
    }

    /// User plus system CPU seconds of exactly that process, or nil when it is gone.
    public static func cpuSeconds(of identity: Identity) -> Double? {
        guard isRunning(identity) else { return nil }
        return resourceUsage(of: identity.pid).cpu
    }

    /// Ends exactly that web content process with SIGKILL. Only a WebKit web content process of
    /// this user that started when the identity says can be hit, so a pid that was used again
    /// meanwhile is left alone. Returns true when the signal was sent.
    @discardableResult
    public static func kill(_ identity: Identity) -> Bool {
        guard isRunning(identity) else { return false }
        return Darwin.kill(identity.pid, SIGKILL) == 0
    }

    // MARK: Reading the process table

    private struct Helper {
        let identity: Identity
        let role: String
    }

    private static func helpers() -> [Helper] {
        let capacity = Int(proc_listallpids(nil, 0))
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity + 64)
        let count = Int(proc_listallpids(&pids, Int32(MemoryLayout<pid_t>.size * pids.count)))
        guard count > 0 else { return [] }
        return pids.prefix(count).compactMap { pid in pid > 0 && pid != getpid() ? helper(pid: pid) : nil }
    }

    /// A WebKit helper of this user with that pid, or nil.
    private static func helper(pid: pid_t) -> Helper? {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        let full = path.withUnsafeBufferPointer { buffer in buffer.baseAddress.map { String(cString: $0) } ?? "" }
        guard let role = role(ofExecutable: (full as NSString).lastPathComponent) else { return nil }
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0,
              info.pbi_uid == getuid() else { return nil }
        let started = Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec)
        return Helper(identity: Identity(pid: pid, started: started), role: role)
    }

    private static func isOurs(_ pid: pid_t, ownName: String) -> Bool {
        guard let name = NSRunningApplication(processIdentifier: pid)?.localizedName else { return false }
        return name.hasPrefix(ownName + " ")
    }

    static func role(ofExecutable name: String) -> String? {
        guard name.hasPrefix("com.apple.WebKit.") else { return nil }
        if name.hasPrefix("com.apple.WebKit.WebContent") { return "web-content" }
        if name.hasPrefix("com.apple.WebKit.Networking") { return "networking" }
        if name.hasPrefix("com.apple.WebKit.GPU") { return "gpu" }
        return nil
    }

    /// `proc_pid_rusage` answers for processes of the same user. Its times are in Mach time units.
    static func resourceUsage(of pid: pid_t) -> (footprint: UInt64, cpu: Double) {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        guard result == 0 else { return (0, 0) }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = Double(info.ri_user_time) + Double(info.ri_system_time)
        let nanoseconds = timebase.denom == 0 ? ticks : ticks * Double(timebase.numer) / Double(timebase.denom)
        return (info.ri_phys_footprint, nanoseconds / 1_000_000_000)
    }
}
