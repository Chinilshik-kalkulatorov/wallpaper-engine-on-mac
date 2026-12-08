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

    /// True while a Steam client runs on this Mac, and also when the process table could not be
    /// read: what is decided by this answer (writing the application cache, starting the client)
    /// must not happen next to a client nobody can see. `list` is replaceable for tests.
    public static func steamClientIsRunning(list: () -> [String]? = { ProcessList.readNames() }) -> Bool {
        guard let names = list() else { return true }
        return names.contains(steamClientName)
    }
}
