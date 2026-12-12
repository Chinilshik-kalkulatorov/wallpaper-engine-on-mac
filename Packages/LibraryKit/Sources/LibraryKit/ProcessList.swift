import Darwin
import Foundation

/// The names of the processes of this Mac, through `proc_listallpids` and `proc_name` (libproc).
///
/// No application is addressed, nothing is scripted and no permission is needed: the two calls read
/// the kernel's process table, and a process of another user simply has no name here. Used for one
/// question: does a Steam client (`steam_osx`) run right now.
public enum ProcessList {
    /// The process name of the Steam client on macOS.
    public static let steamClientName = "steam_osx"

    /// The names of all processes whose name can be read, in no particular order; nil when the
    /// process table itself could not be read (the call failed, or the table kept outgrowing the
    /// buffer). Nil means "unknown", never "nothing runs".
    public static func readNames() -> [String]? {
        // Asked again when the table grew between the two calls.
        for _ in 0..<4 {
            let count = proc_listallpids(nil, 0)
            guard count > 0 else { return nil }
            var pids = [pid_t](repeating: 0, count: Int(count) + 64)
            let filled = pids.withUnsafeMutableBytes { buffer in
                proc_listallpids(buffer.baseAddress, Int32(buffer.count))
            }
            guard filled > 0 else { return nil }
            if Int(filled) >= pids.count { continue }
            var names: [String] = []
            names.reserveCapacity(Int(filled))
            var buffer = [CChar](repeating: 0, count: 256)
            for pid in pids[0..<Int(filled)] where pid > 0 {
                let length = buffer.withUnsafeMutableBytes { raw in
                    proc_name(pid, raw.baseAddress, UInt32(raw.count))
                }
                guard length > 0 else { continue }
                names.append(String(decoding: buffer[0..<Int(length)].map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
            return names
        }
        return nil
    }

    /// The names of all processes whose name can be read; empty when the table could not be read.
    public static func names() -> [String] {
        readNames() ?? []
    }

    /// True while a process of exactly this name exists; false also when the table could not be
    /// read. A caller that must not act next to such a process asks `steamClientIsRunning`.
    public static func isRunning(named name: String) -> Bool {
        names().contains(name)
    }

    /// One process: its id and the moment it started (seconds since 1970, microseconds kept). The
    /// two together name one client run of the keeper (1.1.1): a process id alone can come back.
    public struct Entry: Sendable, Hashable, Codable {
        public var pid: Int32
        /// 0 when the start could not be read.
        public var started: Double

        public init(pid: Int32, started: Double) {
            self.pid = pid
            self.started = started
        }
    }

    /// The processes of exactly this name with their start, through `proc_listallpids`,
    /// `proc_name` and `proc_pidinfo(PROC_PIDTBSDINFO)`; nil when the process table could not be
    /// read (unknown, never "none").
    /// Review fix: a process of this account whose executable is the given path.
    public static func isOwn(_ pid: pid_t, executable: String) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else { return false }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        guard length > 0 else { return false }
        let path = String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path == executable
    }

    public static func processes(named name: String) -> [Entry]? {
        for _ in 0..<4 {
            let count = proc_listallpids(nil, 0)
            guard count > 0 else { return nil }
            var pids = [pid_t](repeating: 0, count: Int(count) + 64)
            let filled = pids.withUnsafeMutableBytes { buffer in
                proc_listallpids(buffer.baseAddress, Int32(buffer.count))
            }
            guard filled > 0 else { return nil }
            if Int(filled) >= pids.count { continue }
            let wanted = Array(name.utf8)
            var found: [Entry] = []
            var buffer = [CChar](repeating: 0, count: 256)
            for pid in pids[0..<Int(filled)] where pid > 0 {
                let length = buffer.withUnsafeMutableBytes { raw in
                    proc_name(pid, raw.baseAddress, UInt32(raw.count))
                }
                guard Int(length) == wanted.count,
                      buffer[0..<Int(length)].map({ UInt8(bitPattern: $0) }) == wanted else { continue }
                var info = proc_bsdinfo()
                let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
                let read = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
                let started = read == size ? Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000 : 0
                found.append(Entry(pid: pid, started: started))
            }
            return found
        }
        return nil
    }

    /// True while a Steam client runs on this Mac, and also when the process table could not be
    /// read: what is decided by this answer (writing the application cache, starting the client)
    /// must not happen next to a client nobody can see. `list` is replaceable for tests.
    public static func steamClientIsRunning(list: () -> [String]? = { ProcessList.readNames() }) -> Bool {
        guard let names = list() else { return true }
        return names.contains(steamClientName)
    }
}
