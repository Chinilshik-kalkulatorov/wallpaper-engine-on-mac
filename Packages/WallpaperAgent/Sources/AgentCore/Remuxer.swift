import Foundation

/// Runs a helper program to completion without blocking a thread, with a time limit, and keeps
/// track of running helpers so the agent can end them when it quits. Cancelling the task that
/// waits for the helper ends the helper.
public enum HelperProcess {
    public struct Outcome: Sendable {
        public let status: Int32
        public let standardError: String
        public let timedOut: Bool
        /// The waiting task was cancelled and the helper was ended for that reason.
        public let cancelled: Bool
    }

    private final class Box: @unchecked Sendable {
        let process = Process()
        private let lock = NSLock()
        private var launched = false
        private var cancelRequested = false
        private var timedOut = false

        /// Returns true when a cancellation arrived before the launch; the caller then ends the helper.
        func markLaunched() -> Bool {
            lock.lock(); defer { lock.unlock() }
            launched = true
            return cancelRequested
        }

        /// Returns true when the helper is already launched; the caller then ends it.
        func requestCancel() -> Bool {
            lock.lock(); defer { lock.unlock() }
            cancelRequested = true
            return launched
        }

        /// Asks the helper to end (SIGTERM) and, if it is still there after `grace` seconds, ends it
        /// (SIGKILL), so that waiting for a helper that ignores the request cannot last for ever.
        func end(grace: TimeInterval) {
            guard process.isRunning else { return }
            process.terminate()
            let pid = process.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + max(grace, 0)) { [self] in
                if process.isRunning { kill(pid, SIGKILL) }
            }
        }

        func markTimedOut() { lock.lock(); timedOut = true; lock.unlock() }
        var didTimeOut: Bool { lock.lock(); defer { lock.unlock() }; return timedOut }
        var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelRequested }
    }

    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var running: [ObjectIdentifier: Box] = [:]
        func add(_ box: Box) { lock.lock(); running[ObjectIdentifier(box)] = box; lock.unlock() }
        func remove(_ box: Box) { lock.lock(); running[ObjectIdentifier(box)] = nil; lock.unlock() }
        func all() -> [Box] { lock.lock(); defer { lock.unlock() }; return Array(running.values) }
    }

    private static let registry = Registry()

    /// Ends every helper that is still running. Called when the agent quits.
    public static func terminateAll() {
        for box in registry.all() where box.process.isRunning {
            box.process.terminate()
        }
    }

    /// Start of the name of a helper's error file; the pid of the process that started it follows.
    static let errorFilePrefix = "driftglass-helper-"

    public static func isAlive(_ pid: pid_t) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    /// The pid in a name of the form `<prefix><pid>-<rest>`, or nil.
    static func ownerPID(ofFileNamed name: String, prefix: String) -> pid_t? {
        guard name.hasPrefix(prefix) else { return nil }
        let digits = name.dropFirst(prefix.count).prefix { $0 != "-" }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return pid_t(digits)
    }

    /// Deletes the error files of helpers whose starting process no longer exists (an agent that
    /// was killed cannot clean up after itself). Returns the number of files removed.
    @discardableResult
    public static func removeStaleErrorFiles(in directory: URL = FileManager.default.temporaryDirectory,
                                             isAlive: (pid_t) -> Bool = HelperProcess.isAlive) -> Int {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return 0 }
        var removed = 0
        for name in names where name.hasPrefix(errorFilePrefix) && name.hasSuffix(".err") {
            guard let owner = ownerPID(ofFileNamed: name, prefix: errorFilePrefix), owner != getpid(), !isAlive(owner) else { continue }
            if (try? manager.removeItem(at: directory.appendingPathComponent(name))) != nil { removed += 1 }
        }
        return removed
    }

    /// Seconds a helper gets to end after it was asked to, before it is killed.
    public static let defaultKillGrace: TimeInterval = TimeLimits.helperKillGrace

    public static func run(executable: URL, arguments: [String], timeout: TimeInterval,
                           killGrace: TimeInterval = defaultKillGrace) async throws -> Outcome {
        let errorFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(errorFilePrefix)\(getpid())-\(UUID().uuidString).err")
        FileManager.default.createFile(atPath: errorFile.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: errorFile) }
        let errorHandle = try FileHandle(forWritingTo: errorFile)
        defer { try? errorHandle.close() }

        let box = Box()
        box.process.executableURL = executable
        box.process.arguments = arguments
        box.process.standardInput = FileHandle.nullDevice
        box.process.standardOutput = FileHandle.nullDevice
        // A file, not a pipe: a chatty helper can never block on a full pipe.
        box.process.standardError = errorHandle

        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.process.terminationHandler = { finished in
                    registry.remove(box)
                    continuation.resume(returning: finished.terminationStatus)
                }
                registry.add(box)
                do {
                    try box.process.run()
                    if box.markLaunched() {
                        box.end(grace: killGrace)
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + max(timeout, 0)) {
                        if box.process.isRunning {
                            box.markTimedOut()
                            box.end(grace: killGrace)
                        }
                    }
                } catch {
                    registry.remove(box)
                    box.process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if box.requestCancel() {
                box.end(grace: killGrace)
            }
        }
        let text = (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
        return Outcome(status: status, standardError: text, timedOut: box.didTimeOut, cancelled: box.wasCancelled)
    }
}

public enum RemuxError: Error, Equatable, Sendable, CustomStringConvertible {
    case ffmpegMissing(searched: [String])
    case sourceUnreadable(String)
    case insufficientDisk(neededBytes: UInt64, freeBytes: UInt64)
    case failed(status: Int32, message: String)
    /// ffmpeg finds no video stream to copy (cover art of an audio file is not one).
    case noVideoStream
    case timedOut(seconds: Int)
    /// The request this copy was made for was withdrawn (a `stop` arrived).
    case cancelled
    case io(String)

    public var description: String {
        switch self {
        case .ffmpegMissing(let searched):
            return "ffmpeg is not installed (looked for \(searched.joined(separator: ", ")))"
        case .sourceUnreadable(let reason):
            return "the source file cannot be read: \(reason)"
        case .insufficientDisk(let needed, let free):
            return "not enough free disk space for the remuxed copy (need \(needed >> 20) MiB, \(free >> 20) MiB free)"
        case .failed(let status, let message):
            return "ffmpeg could not remux the file without re-encoding (exit \(status)): \(message)"
        case .noVideoStream:
            return "ffmpeg finds no video stream in it either (the cover art of an audio file does not count as one)"
        case .timedOut(let seconds):
            return "ffmpeg did not finish within \(seconds) s"
        case .cancelled:
            return "the remux was cancelled"
        case .io(let reason):
            return "remux cache error: \(reason)"
        }
    }
}

public struct RemuxResult: Equatable, Sendable {
    public let url: URL
    /// True when an existing cache entry was reused.
    public let fromCache: Bool
    /// False when the audio stream could not be copied into MP4 and was left out. Only meaningful
    /// for a fresh remux; whether a file has audio is established by probing it.
    public let audioIncluded: Bool
}

/// Copies the streams of a container AVFoundation cannot open (WebM, MKV) into an MP4 in the cache,
/// with the Homebrew ffmpeg as an external tool. Nothing is re-encoded.
public struct Remuxer: Sendable {
    public let cacheDirectory: URL
    /// The ffmpeg binary, or nil when none is installed.
    public let ffmpeg: URL?
    public let searchedPaths: [String]
    public let limitBytes: UInt64
    public let timeout: TimeInterval
    /// Free space that must remain after the copy.
    public let diskReserveBytes: UInt64

    public init(cacheDirectory: URL, ffmpeg: URL?, searchedPaths: [String] = RemuxCache.defaultFFmpegCandidates,
                limitBytes: UInt64 = RemuxCache.defaultLimitBytes, timeout: TimeInterval = 600,
                diskReserveBytes: UInt64 = 1 << 30) {
        self.cacheDirectory = cacheDirectory
        self.ffmpeg = ffmpeg
        self.searchedPaths = searchedPaths
        self.limitBytes = limitBytes
        self.timeout = timeout
        self.diskReserveBytes = diskReserveBytes
    }

    /// Where the remuxed copy of `source` lives (whether or not it exists yet).
    public func cacheURL(for source: URL) throws -> URL {
        do {
            let fingerprint = try RemuxCache.fingerprint(of: source)
            return cacheDirectory.appendingPathComponent(RemuxCache.fileName(for: fingerprint))
        } catch {
            throw RemuxError.sourceUnreadable(error.localizedDescription)
        }
    }

    /// `keep` names cache files that are being played and must survive eviction. `videoTag` forces
    /// the tag of the video sample entry (`RemuxCache.hevcTag`). All ffmpeg runs of the call end by
    /// `deadline` (default: `timeout` seconds from now).
    public func remux(source: URL, keep: Set<String> = [], videoTag: String? = nil, deadline: Date? = nil) async throws -> RemuxResult {
        let deadline = deadline ?? Date().addingTimeInterval(timeout)
        let manager = FileManager.default
        let target = try cacheURL(for: source)
        if let size = try? manager.attributesOfItem(atPath: target.path)[.size] as? NSNumber, size.uint64Value > 0 {
            // Mark as recently used for eviction.
            try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
            return RemuxResult(url: target, fromCache: true, audioIncluded: true)
        }
        guard let ffmpeg else { throw RemuxError.ffmpegMissing(searched: searchedPaths) }
        do {
            try manager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        } catch {
            throw RemuxError.io(error.localizedDescription)
        }

        let sourceSize = ((try? manager.attributesOfItem(atPath: source.path)[.size]) as? NSNumber)?.uint64Value ?? 0
        if let free = Self.freeBytes(at: cacheDirectory) {
            let needed = sourceSize + diskReserveBytes
            guard free >= needed else { throw RemuxError.insufficientDisk(neededBytes: needed, freeBytes: free) }
        }

        let partial = cacheDirectory.appendingPathComponent("\(Self.partialPrefix)\(getpid())-\(UUID().uuidString).mp4")
        defer { try? manager.removeItem(at: partial) }

        var audioIncluded = true
        var outcome = try await runFFmpeg(ffmpeg, input: source, output: partial, includeAudio: true,
                                          videoTag: videoTag, deadline: deadline)
        if outcome.status != 0 && !outcome.timedOut && !outcome.cancelled {
            // Some audio codecs (for example Vorbis) have no place in MP4. The picture still does.
            try? manager.removeItem(at: partial)
            // If this fails too, its message is about the video stream, which is the one that matters.
            outcome = try await runFFmpeg(ffmpeg, input: source, output: partial, includeAudio: false,
                                          videoTag: videoTag, deadline: deadline)
            audioIncluded = false
        }
        if outcome.cancelled { throw RemuxError.cancelled }
        if outcome.timedOut { throw RemuxError.timedOut(seconds: Int(timeout)) }
        guard outcome.status == 0 else {
            // What ffmpeg says when `-map 0:V:0` selects nothing. Its last lines only talk about options.
            if outcome.standardError.contains("matches no streams") { throw RemuxError.noVideoStream }
            throw RemuxError.failed(status: outcome.status, message: Self.lastLines(outcome.standardError))
        }
        let producedSize = ((try? manager.attributesOfItem(atPath: partial.path)[.size]) as? NSNumber)?.uint64Value ?? 0
        guard producedSize > 0 else {
            throw RemuxError.failed(status: 0, message: "ffmpeg produced an empty file")
        }
        do {
            try? manager.removeItem(at: target)
            try manager.moveItem(at: partial, to: target)
        } catch {
            throw RemuxError.io(error.localizedDescription)
        }
        evict(keep: keep.union([target.lastPathComponent]))
        return RemuxResult(url: target, fromCache: false, audioIncluded: audioIncluded)
    }

    /// Removes a cache entry that turned out to be unplayable.
    public func discard(_ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL == cacheDirectory.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Deletes least recently used entries beyond the size limit, and leftovers of crashed runs.
    public func evict(keep: Set<String>) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: cacheDirectory.path) else { return }
        var entries: [CacheEntry] = []
        for name in names {
            let path = cacheDirectory.appendingPathComponent(name).path
            guard let attributes = try? manager.attributesOfItem(atPath: path) else { continue }
            let modified = (attributes[.modificationDate] as? Date) ?? .distantPast
            if name.hasPrefix(Self.partialPrefix) {
                // A partial file older than the time limit belongs to a run that no longer exists.
                if Date().timeIntervalSince(modified) > timeout + 60 { try? manager.removeItem(atPath: path) }
                continue
            }
            guard name.hasSuffix(".mp4") else { continue }
            let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            entries.append(CacheEntry(name: name, size: size, lastUsed: modified))
        }
        for name in RemuxCache.evictionPlan(entries: entries, limitBytes: limitBytes, keep: keep) {
            try? manager.removeItem(at: cacheDirectory.appendingPathComponent(name))
        }
    }

    /// Start of the name of a copy that is still being written; the pid of the agent follows.
    static let partialPrefix = ".partial-"

    /// Deletes the partial copies of agents that no longer exist. An agent that was killed cannot
    /// remove its own, and `evict` only runs after a later successful remux. Called at agent start.
    /// Returns the names removed.
    @discardableResult
    public func removeStaleLeftovers(isAlive: (pid_t) -> Bool = HelperProcess.isAlive) -> [String] {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: cacheDirectory.path) else { return [] }
        var removed: [String] = []
        for name in names.sorted() where name.hasPrefix(Self.partialPrefix) {
            // A name without a readable pid is left to the age rule in `evict`.
            guard let owner = HelperProcess.ownerPID(ofFileNamed: name, prefix: Self.partialPrefix),
                  owner != getpid(), !isAlive(owner) else { continue }
            if (try? manager.removeItem(at: cacheDirectory.appendingPathComponent(name))) != nil { removed.append(name) }
        }
        return removed
    }

    private func runFFmpeg(_ ffmpeg: URL, input: URL, output: URL, includeAudio: Bool, videoTag: String?,
                           deadline: Date) async throws -> HelperProcess.Outcome {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else {
            return HelperProcess.Outcome(status: -1, standardError: "", timedOut: true, cancelled: false)
        }
        let arguments = RemuxCache.ffmpegArguments(input: input.path, output: output.path, includeAudio: includeAudio,
                                                   videoTag: videoTag)
        do {
            return try await HelperProcess.run(executable: ffmpeg, arguments: arguments, timeout: remaining)
        } catch {
            throw RemuxError.failed(status: -1, message: "ffmpeg could not be started: \(error.localizedDescription)")
        }
    }

    private static func freeBytes(at url: URL) -> UInt64? {
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
              let capacity = values.volumeAvailableCapacity else { return nil }
        return UInt64(max(capacity, 0))
    }

    private static func lastLines(_ text: String, limit: Int = 3) -> String {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        let tail = lines.suffix(limit).joined(separator: " | ")
        return tail.isEmpty ? "no message" : tail
    }
}
