import Darwin
import Foundation
import MachO

// How the application was started. The owner adds it to Steam once; this record then shows how
// Steam starts a non-Steam shortcut (arguments, environment, parent process, injected libraries)
// and what it sends when STOP is pressed. Values that could identify the Steam account or the
// user are masked before anything is written.

public struct ProcessEntry: Sendable, Equatable {
    public let pid: Int32
    /// Executable path, masked. Empty when the system does not tell.
    public let path: String

    public init(pid: Int32, path: String) {
        self.pid = pid
        self.path = path
    }
}

public struct LaunchFacts: Sendable, Equatable {
    public var executable: String
    public var arguments: [String]
    public var workingDirectory: String
    /// The parent first, then its parent, up to launchd.
    public var ancestors: [ProcessEntry]
    /// Arguments of the direct parent, masked.
    public var parentArguments: [String]
    /// The variables that matter, sorted by name, values masked.
    public var environment: [EnvironmentEntry]
    /// Loaded images that come from Steam or look like an overlay.
    public var injectedLibraries: [String]
    public var launchedFromSteam: Bool

    public struct EnvironmentEntry: Sendable, Equatable {
        public let name: String
        public let value: String
    }

    /// The record as lines for the log and the diagnostics window.
    public func lines() -> [String] {
        var lines: [String] = []
        lines.append(Text.factFromSteam(launchedFromSteam))
        lines.append(Text.factExecutable(executable))
        lines.append(Text.factArguments(arguments))
        lines.append(Text.factWorkingDirectory(workingDirectory))
        if ancestors.isEmpty {
            lines.append(Text.factParentUnknown)
        }
        for (index, entry) in ancestors.enumerated() {
            lines.append(Text.factAncestor(level: index, pid: entry.pid, path: entry.path))
        }
        if !parentArguments.isEmpty {
            lines.append(Text.factParentArguments(parentArguments))
        }
        lines.append(Text.factEnvironmentHeader(environment.count))
        for entry in environment {
            lines.append("    \(entry.name) = \(entry.value)")
        }
        lines.append(Text.factLibrariesHeader(injectedLibraries.count))
        for library in injectedLibraries {
            lines.append("    \(library)")
        }
        return lines
    }
}

public enum LaunchFactsCollector {
    /// Variables worth recording: everything Steam sets, the dynamic-loader variables it uses to
    /// inject its overlay, and what LaunchServices sets when it starts an application.
    static let interestingPrefixes = ["Steam", "STEAM", "steam", "DYLD_", "LD_", "SUPPRESS_", "SDL_", "ENABLE_VK",
                                      "__CF", "XPC_SERVICE_NAME", "XPC_FLAGS", "PRESSURE_VESSEL", "PROTON"]
    /// How much of the parent's command line is recorded: enough to see how Steam starts the
    /// application, not a whole shell script.
    static let maximumParentArguments = 24
    static let maximumParentArgumentLength = 300
    /// Variables left out although their prefix matches: they say nothing about the start and
    /// carry the user id.
    static let ignoredNames: Set<String> = ["__CF_USER_TEXT_ENCODING"]
    /// Variables whose value names the account or the user: only their length is recorded.
    static let maskedNames: Set<String> = ["steamappuser", "steamuser", "steamid", "steamuserdatafolder",
                                           "steam_user", "steamuserid"]
    /// Parts of a variable name that mark a secret or an identity.
    static let maskedNameParts = ["token", "ticket", "password", "passwd", "secret", "cookie", "auth", "login",
                                  "account", "apikey", "api_key", "session"]
    /// Variables that show a start through the Steam client.
    static let steamMarkers: Set<String> = ["SteamClientLaunch", "SteamGameId", "SteamOverlayGameId", "SteamAppId",
                                            "SteamEnv", "STEAM_RUNTIME", "SteamNoOverlayUIDrawing"]

    public struct Identity: Sendable, Equatable {
        public let home: String
        public let user: String

        public init(home: String, user: String) {
            self.home = home
            self.user = user
        }

        public static var current: Identity { Identity(home: NSHomeDirectory(), user: NSUserName()) }
    }

    /// Takes the identity out of a text (case ignored, as the file system and account names ignore
    /// it): the home folder becomes `~`, the user's folder under
    /// `/Users/` becomes `/Users/<user>`, a 17-digit Steam id becomes `<steamid64>`, and the account number of
    /// a `userdata/<number>` path becomes `<account>`.
    public static func mask(_ text: String, identity: Identity) -> String {
        var result = text
        // A name counts only as a whole path component: "/Users/al" is not part of "/Users/alice".
        let boundary = "(?![A-Za-z0-9._-])"
        if identity.home.count > 1 {
            result = result.replacingOccurrences(of: NSRegularExpression.escapedPattern(for: identity.home) + boundary,
                                                 with: "~", options: [.regularExpression, .caseInsensitive])
        }
        if !identity.user.isEmpty {
            result = result.replacingOccurrences(of: "/Users/" + NSRegularExpression.escapedPattern(for: identity.user) + boundary,
                                                 with: "/Users/<user>", options: [.regularExpression, .caseInsensitive])
        }
        // The bare user name as a word of its own (a folder named after the user, an argument).
        // Names that are ordinary words of such a log are left alone, or the log would say nothing.
        if identity.user.count >= 3, !commonWords.contains(identity.user.lowercased()) {
            result = result.replacingOccurrences(
                of: "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: identity.user) + "(?![A-Za-z0-9])",
                with: "<user>", options: [.regularExpression, .caseInsensitive])
        }
        result = result.replacingOccurrences(of: #"(?<![0-9])7656119[0-9]{10}(?![0-9])"#, with: "<steamid64>",
                                             options: .regularExpression)
        result = result.replacingOccurrences(of: #"userdata/[0-9]+"#, with: "userdata/<account>",
                                             options: .regularExpression)
        return singleLine(result)
    }

    static let commonWords: Set<String> = ["steam", "user", "users", "admin", "root", "games", "game", "shared", "guest"]

    /// One line: control characters are written as spaces, and a very long value is cut.
    static func singleLine(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let hostile = scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
                || scalar.value == 0x2028 || scalar.value == 0x2029
            scalars.append(hostile ? " " : scalar)
        }
        let result = String(scalars)
        return result.count > 2000 ? String(result.prefix(2000)) + "…" : result
    }

    static func isMaskedName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return maskedNames.contains(lower) || maskedNameParts.contains { lower.contains($0) }
    }

    /// The pure part: builds the record from values that were read elsewhere.
    public static func make(arguments: [String], workingDirectory: String, environment: [String: String],
                            ancestors: [ProcessEntry], parentArguments: [String], images: [String],
                            identity: Identity) -> LaunchFacts {
        func isRecorded(_ name: String) -> Bool {
            !ignoredNames.contains(name) && interestingPrefixes.contains { name.hasPrefix($0) }
        }
        // The values of the masked variables are also taken out wherever else they occur (a parent's
        // command line may repeat the account name). Only variables that are recorded count: a
        // value of some unrelated variable must not blank parts of the record by coincidence.
        let secrets = environment.filter { isRecorded($0.key) && isMaskedName($0.key) && $0.value.count >= 4 }.map(\.value)
        func clean(_ text: String) -> String {
            var result = text
            // Account names are case-insensitive and are often typed differently in different places.
            for secret in secrets {
                result = result.replacingOccurrences(of: secret, with: Text.hiddenValue, options: .caseInsensitive)
            }
            return mask(result, identity: identity)
        }
        let entries = environment
            .filter { isRecorded($0.key) }
            .sorted { $0.key < $1.key }
            .map { pair -> LaunchFacts.EnvironmentEntry in
                let value = isMaskedName(pair.key) ? Text.maskedValue(pair.value.count) : clean(pair.value)
                return LaunchFacts.EnvironmentEntry(name: singleLine(pair.key), value: value)
            }
        let executable = arguments.first ?? ""
        let ownImage = URL(fileURLWithPath: executable).resolvingSymlinksInPath().path
        let libraries = images.filter { image in
            // The application's own executable must not count, whatever its path contains.
            if URL(fileURLWithPath: image).resolvingSymlinksInPath().path == ownImage { return false }
            let lower = image.lowercased()
            return lower.contains("steam") || lower.contains("overlay")
        }.map(clean)
        let maskedAncestors = ancestors.map { ProcessEntry(pid: $0.pid, path: clean($0.path)) }
        let fromSteam = environment.keys.contains { steamMarkers.contains($0) }
            || ancestors.contains { $0.path.lowercased().contains("steam") }
            || !libraries.isEmpty
        return LaunchFacts(executable: clean(executable),
                           arguments: arguments.dropFirst().map(clean),
                           workingDirectory: clean(workingDirectory),
                           ancestors: maskedAncestors,
                           parentArguments: parentArguments.prefix(maximumParentArguments).map {
                               clean(String($0.prefix(maximumParentArgumentLength)))
                           },
                           environment: entries,
                           injectedLibraries: libraries,
                           launchedFromSteam: fromSteam)
    }

    /// Reads the facts of this process.
    public static func collect() -> LaunchFacts {
        var ancestors: [ProcessEntry] = []
        var pid = getppid()
        while pid > 0, ancestors.count < 24 {
            ancestors.append(ProcessEntry(pid: pid, path: ProcessInspector.executablePath(of: pid) ?? ""))
            guard pid != 1, let next = ProcessInspector.parent(of: pid), next != pid else { break }
            pid = next
        }
        var images: [String] = []
        for index in 0..<_dyld_image_count() {
            if let name = _dyld_get_image_name(index) { images.append(String(cString: name)) }
        }
        let parentArguments = getppid() > 1 ? (ProcessInspector.arguments(of: getppid()) ?? []) : []
        return make(arguments: CommandLine.arguments,
                    workingDirectory: FileManager.default.currentDirectoryPath,
                    environment: ProcessInfo.processInfo.environment,
                    ancestors: ancestors, parentArguments: parentArguments, images: images,
                    identity: .current)
    }
}

/// Reads facts about processes of the same user. Nothing here needs a permission.
public enum ProcessInspector {
    public static func executablePath(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    public static func parent(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// The processes whose parent is `pid`.
    public static func children(of pid: Int32) -> [Int32] {
        guard pid > 0 else { return [] }
        var buffer = [Int32](repeating: 0, count: 256)
        let count = buffer.withUnsafeMutableBytes { raw in proc_listchildpids(pid, raw.baseAddress, Int32(raw.count)) }
        guard count > 0 else { return [] }
        return Array(buffer.prefix(min(Int(count), buffer.count))).filter { $0 > 0 }
    }

    /// The argument vector of a process (`KERN_PROCARGS2`: the count, the executable path, padding,
    /// then the arguments, each ended by a zero byte).
    public static func arguments(of pid: Int32) -> [String]? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, UInt32(name.count), nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, UInt32(name.count), &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let bytes = Array(buffer[0..<size])
        let count = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16 | Int(bytes[3]) << 24
        guard count > 0, count < 4096 else { return nil }
        var index = MemoryLayout<Int32>.size
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        var result: [String] = []
        while result.count < count, index < bytes.count {
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            result.append(String(decoding: bytes[start..<index], as: UTF8.self))
            index += 1
        }
        return result
    }
}

/// The launch log: plain text, one line per fact, appended. Rotates once at 1 MiB.
public struct LaunchLog: Sendable {
    public let url: URL
    public static let maximumBytes = 1 << 20

    public init(url: URL) {
        self.url = url
    }

    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter.string(from: date)
    }

    /// The line as it is written: time, process id, text (kept on one line).
    public static func format(_ text: String, date: Date = Date(), pid: Int32 = getpid()) -> String {
        "[\(stamp(date))] [pid \(pid)] \(LaunchFactsCollector.singleLine(text))"
    }

    /// Appends lines. Returns them as written. A log that cannot be written is not an error the
    /// application stops for; the lines are still returned for the diagnostics window.
    @discardableResult
    public func append(_ texts: [String], date: Date = Date()) -> [String] {
        let lines = texts.map { Self.format($0, date: date) }
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        let manager = FileManager.default
        if let size = (try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
           size.intValue + data.count > Self.maximumBytes {
            let old = url.appendingPathExtension("1")
            try? manager.removeItem(at: old)
            try? manager.moveItem(at: url, to: old)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            manager.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
        return lines
    }

    /// The end of the log, at most `maximumBytes` of it.
    public func tail(maximumBytes: Int = 256 * 1024) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        let slice = data.count > maximumBytes ? data.suffix(maximumBytes) : data
        var text = String(decoding: slice, as: UTF8.self)
        if data.count > maximumBytes, let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        return text
    }
}
