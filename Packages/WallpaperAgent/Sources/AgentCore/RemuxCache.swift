import CryptoKit
import Foundation

/// Identifies one version of a source file. A changed size or modification time gives a new name,
/// so an edited file is never played from a stale cache entry.
public struct SourceFingerprint: Equatable, Sendable {
    public let path: String
    public let size: UInt64
    public let modificationNanoseconds: Int64

    public init(path: String, size: UInt64, modificationNanoseconds: Int64) {
        self.path = path
        self.size = size
        self.modificationNanoseconds = modificationNanoseconds
    }
}

public struct CacheEntry: Equatable, Sendable {
    public let name: String
    public let size: UInt64
    public let lastUsed: Date

    public init(name: String, size: UInt64, lastUsed: Date) {
        self.name = name
        self.size = size
        self.lastUsed = lastUsed
    }
}

/// Naming and housekeeping of the remux cache (pure functions; the work is in `Remuxer`).
public enum RemuxCache {
    /// Default ceiling for the cache. The disk has about 13 GiB free.
    public static let defaultLimitBytes: UInt64 = 2 << 30

    /// `<16 hex digits of SHA-256>-<readable stem>.mp4`.
    public static func fileName(for fingerprint: SourceFingerprint) -> String {
        let key = "v1\n\(fingerprint.path)\n\(fingerprint.size)\n\(fingerprint.modificationNanoseconds)"
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        let stem = sanitizedStem(URL(fileURLWithPath: fingerprint.path).deletingPathExtension().lastPathComponent)
        return "\(hex)-\(stem).mp4"
    }

    /// Reduces a file name to ASCII letters, digits, dash and underscore, at most 40 characters.
    public static func sanitizedStem(_ name: String) -> String {
        var result = ""
        var lastWasDash = false
        for scalar in name.unicodeScalars {
            let isSafe = (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || scalar == "_"
            if isSafe {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash && !result.isEmpty {
                result.append("-")
                lastWasDash = true
            }
            if result.count >= 40 { break }
        }
        while result.hasSuffix("-") { result.removeLast() }
        return result.isEmpty ? "video" : result
    }

    /// The fingerprint of the file itself: a symbolic link is followed, so a link whose target
    /// changes does not keep playing the copy of the old target.
    public static func fingerprint(of url: URL) throws -> SourceFingerprint {
        let real = url.resolvingSymlinksInPath().standardizedFileURL
        let attributes = try FileManager.default.attributesOfItem(atPath: real.path)
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let modified = (attributes[.modificationDate] as? Date) ?? Date(timeIntervalSince1970: 0)
        let nanoseconds = Int64((modified.timeIntervalSince1970 * 1_000_000_000).rounded())
        return SourceFingerprint(path: real.path, size: size, modificationNanoseconds: nanoseconds)
    }

    /// The sample-entry tag AVFoundation needs for HEVC. ffmpeg writes "hev1" when it copies an HEVC
    /// stream out of Matroska, and AVFoundation reports that as not decodable.
    public static let hevcTag = "hvc1"
    /// The HEVC tag AVFoundation refuses.
    public static let refusedHEVCTag = "hev1"

    /// Stream copy into MP4: no re-encoding. The first real video stream (`V`: cover art and other
    /// attached pictures do not count), and the first audio stream when `includeAudio` is set.
    /// `videoTag` forces the tag of the video sample entry (see `hevcTag`).
    public static func ffmpegArguments(input: String, output: String, includeAudio: Bool, videoTag: String? = nil) -> [String] {
        var arguments = ["-nostdin", "-hide_banner", "-loglevel", "error", "-y", "-i", input, "-map", "0:V:0"]
        if includeAudio {
            arguments += ["-map", "0:a:0?"]
        } else {
            arguments += ["-an"]
        }
        arguments += ["-sn", "-dn", "-c", "copy"]
        if let videoTag {
            arguments += ["-tag:v", videoTag]
        }
        arguments += ["-movflags", "+faststart", "-f", "mp4", output]
        return arguments
    }

    /// Environment variable naming the ffmpeg binary (tests use it to simulate a missing ffmpeg).
    public static let ffmpegVariable = "DRIFTGLASS_FFMPEG"
    public static let defaultFFmpegCandidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]

    /// The ffmpeg to use, or nil. An override that does not point at an executable means "none":
    /// it never falls back silently to another binary.
    public static func locateFFmpeg(environment: [String: String] = ProcessInfo.processInfo.environment,
                                    candidates: [String] = defaultFFmpegCandidates,
                                    isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> URL? {
        if let override = environment[ffmpegVariable] {
            return isExecutable(override) ? URL(fileURLWithPath: override) : nil
        }
        for candidate in candidates where isExecutable(candidate) {
            return URL(fileURLWithPath: candidate)
        }
        return nil
    }

    /// Which entries to delete so that the cache fits into `limitBytes`: least recently used first,
    /// never an entry in `keep` (files being played).
    public static func evictionPlan(entries: [CacheEntry], limitBytes: UInt64, keep: Set<String>) -> [String] {
        var total = entries.reduce(UInt64(0)) { $0 + $1.size }
        guard total > limitBytes else { return [] }
        var plan: [String] = []
        let candidates = entries.filter { !keep.contains($0.name) }.sorted {
            $0.lastUsed == $1.lastUsed ? $0.name < $1.name : $0.lastUsed < $1.lastUsed
        }
        for entry in candidates {
            if total <= limitBytes { break }
            plan.append(entry.name)
            total -= min(total, entry.size)
        }
        return plan
    }
}
