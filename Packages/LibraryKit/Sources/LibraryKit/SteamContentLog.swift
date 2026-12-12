import Foundation

/// What the client's `logs/content_log.txt` says about running and updating applications (1.1.1,
/// rule 3: «Перезапускать Steam сразу» asks instead when something runs).
///
/// The client writes one line per state change of an application, for example (invented values)
/// `[2030-01-02 03:04:05] AppID 123 state changed : Fully Installed,App Running,`. An application
/// counts as running or updating when its **last** such line contains «App Running» or «Update
/// Running». Lines may end in CR LF.
///
/// How much is read (review of 1.1.1): state lines are rare, while Workshop downloads write
/// thousands of other lines a day, so a short fixed tail loses the line of a game that still runs.
/// The log is therefore read whole, up to `tailBytes` (16 MiB), through the read gate
/// (`SteamGate`, rule `downloadLog`); nothing of it is kept. Of a larger log only the last 16 MiB
/// are read, and only when they hold a start of the client (a «Client version: » line), so that
/// the whole current client run is inside; otherwise the reader throws and the window asks.
public enum SteamContentLog {
    /// The most of the end of the log that is read (the whole log while it is smaller).
    public static let tailBytes = 16 * 1024 * 1024
    public static let runningMarks = ["App Running", "Update Running"]
    /// What the client writes at each of its starts.
    public static let clientStartMark = "Client version: "

    /// The app ids, ascending, whose last «AppID N state changed : …» line in `text` contains
    /// «App Running» or «Update Running».
    public static func appsRunningOrUpdating(inLog text: String) -> [Int] {
        appsRunningOrUpdating(bytes: Array(text.utf8))
    }

    /// The same over the bytes of the log (UTF-8; lines end in LF, CR LF or CR). Bytes, not
    /// characters: a 16 MiB log is read in a fraction of a second.
    static func appsRunningOrUpdating(bytes: [UInt8]) -> [Int] {
        lastStates(bytes: bytes).filter { _, state in runningMarks.contains { state.contains($0) } }.map(\.key).sorted()
    }

    /// The text after « state changed : » of each application's last such line (1.1.1 touch-up:
    /// the keeper waits while Steam updates Wallpaper Engine).
    static func lastStates(bytes: [UInt8]) -> [Int: String] {
        let marker = Array("AppID ".utf8)
        let changed = Array(" state changed : ".utf8)
        var last: [Int: String] = [:]
        bytes.withUnsafeBufferPointer { all in
            var start = 0
            let end = all.count
            while start < end {
                var stop = start
                while stop < end, all[stop] != 0x0A, all[stop] != 0x0D { stop += 1 }
                let lineStart = start
                start = stop + 1
                guard let found = firstIndex(of: marker, in: all, from: lineStart, to: stop) else { continue }
                var index = found + marker.count
                var app = 0
                var digits = 0
                while index < stop, digits <= 10, all[index] >= 0x30, all[index] <= 0x39 {
                    app = app * 10 + Int(all[index] - 0x30)
                    digits += 1
                    index += 1
                }
                guard digits > 0, digits <= 10, matches(changed, in: all, at: index, before: stop) else { continue }
                let state = index + changed.count
                last[app] = String(decoding: UnsafeBufferPointer(rebasing: all[state..<stop]), as: UTF8.self)
            }
        }
        return last
    }

    private static func matches(_ needle: [UInt8], in hay: UnsafeBufferPointer<UInt8>, at index: Int, before stop: Int) -> Bool {
        guard index + needle.count <= stop else { return false }
        for offset in 0..<needle.count where hay[index + offset] != needle[offset] { return false }
        return true
    }

    private static func firstIndex(of needle: [UInt8], in hay: UnsafeBufferPointer<UInt8>, from start: Int, to stop: Int) -> Int? {
        guard let first = needle.first, stop - start >= needle.count else { return nil }
        var index = start
        let lastStart = stop - needle.count
        while index <= lastStart {
            if hay[index] == first, matches(needle, in: hay, at: index, before: stop) { return index }
            index += 1
        }
        return nil
    }

    /// The last state text of `app` in the content log of a Steam root (nil when the log says
    /// nothing of it, or there is no log), read through the gate as `appsRunningOrUpdating`.
    public static func lastState(of app: Int, steamRoot: URL, maximumBytes: Int = tailBytes) throws -> String? {
        guard let bytes = try logBytes(steamRoot: steamRoot, maximumBytes: maximumBytes) else { return nil }
        return lastStates(bytes: bytes)[app]
    }

    /// True when `bytes` hold the client's start mark.
    static func holdsClientStart(_ bytes: [UInt8]) -> Bool {
        let mark = Array(clientStartMark.utf8)
        return bytes.withUnsafeBufferPointer { firstIndex(of: mark, in: $0, from: 0, to: $0.count) != nil }
    }

    /// The same for the content log of a Steam root, read through the gate: the whole log while it
    /// is at most `maximumBytes`; a larger one from its last `maximumBytes` (the first, cut line
    /// dropped), and only when those hold a start of the client. An absent log is no application
    /// running (`[]`). A log that cannot be read (a link, not a regular file, an error), or a larger
    /// log whose end holds no start of the client, throws: what runs cannot be told.
    public static func appsRunningOrUpdating(steamRoot: URL, maximumBytes: Int = tailBytes) throws -> [Int] {
        guard let bytes = try logBytes(steamRoot: steamRoot, maximumBytes: maximumBytes) else { return [] }
        return appsRunningOrUpdating(bytes: bytes)
    }

    /// The bytes of the log as described above; nil when there is no log.
    static func logBytes(steamRoot: URL, maximumBytes: Int) throws -> [UInt8]? {
        let gate = SteamGate(steamRoot: steamRoot, alsoGuard: [])
        guard let location = gate.logLocation(.content) else {
            throw LibraryError.steamAccessDenied("the content log is not on the allow-list")
        }
        if gate.entryKind(location) == .absent { return nil }
        let tail = try gate.readTailBytes(location, maximumBytes: maximumBytes)
        if !tail.isWhole, !holdsClientStart(tail.bytes) {
            throw LibraryError.invalid("content_log.txt is larger than \(maximumBytes) bytes and its last \(maximumBytes) bytes hold no start of the client: what runs cannot be told")
        }
        return tail.bytes
    }
}
