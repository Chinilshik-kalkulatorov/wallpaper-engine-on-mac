import AVFoundation
import CoreMedia
import Foundation
import VideoToolbox

/// What AVFoundation reports about a file it can play.
public struct MediaInfo: Equatable, Sendable {
    /// Display size in pixels (after the track's transform).
    public let width: Int
    public let height: Int
    /// Four-character codec code, for example "avc1", "hvc1", "vp09", "av01".
    public let codec: String
    public let frameRate: Double
    /// Duration of the video track in seconds.
    public let duration: Double
    public let hasAudio: Bool
}

public enum MediaProbeError: Error, Equatable, Sendable, CustomStringConvertible {
    case cannotOpen(String)
    case notPlayable
    case noVideoTrack
    case notDecodable(codec: String)
    /// The file did not answer in time (a stalled volume, or something that is not an ordinary file).
    case timedOut(seconds: Int)

    public var description: String {
        switch self {
        case .cannotOpen(let reason): return "AVFoundation cannot open it (\(reason))"
        case .notPlayable: return "AVFoundation reports it as not playable"
        case .noVideoTrack: return "it has no video track"
        case .notDecodable(let codec):
            if codec == RemuxCache.refusedHEVCTag {
                // The Mac decodes HEVC; it is the tag of the sample entry that AVFoundation refuses.
                return "its HEVC video is stored under the container tag \"\(codec)\", which AVFoundation does not play "
                    + "(it plays \"\(RemuxCache.hevcTag)\")"
            }
            return "this Mac has no decoder for its video codec \"\(codec)\""
        case .timedOut(let seconds):
            return "it did not answer within \(seconds) s (a stalled volume, or not an ordinary file)"
        }
    }
}

public enum MediaProbe {
    /// Makes VP9 in MP4 playable: without this call AVFoundation reports "Cannot Decode" on this Mac
    /// (audit, macos-rendering finding 9). Idempotent. Must run before any asset is opened.
    public static func registerSupplementalDecoders() {
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
    }

    /// True when VideoToolbox decodes VP9 in hardware on this Mac.
    public static var hardwareVP9: Bool {
        VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9)
    }

    public static func fourCharacterCode(_ code: FourCharCode) -> String {
        let bytes = [UInt8(code >> 24 & 0xFF), UInt8(code >> 16 & 0xFF), UInt8(code >> 8 & 0xFF), UInt8(code & 0xFF)]
        let printable = bytes.allSatisfy { $0 >= 0x20 && $0 < 0x7F }
        return printable ? String(decoding: bytes, as: UTF8.self) : String(format: "0x%08x", code)
    }

    /// Asks AVFoundation whether it can really play the file: container readable, a video track
    /// present, and a decoder available for it. Gives up after `timeout` seconds, because a read
    /// that never returns (a named pipe, a stalled volume) would otherwise block every later `set`.
    public static func probe(url: URL, timeout: TimeInterval = TimeLimits.probe) async -> Result<MediaInfo, MediaProbeError> {
        await Deadline.run(seconds: timeout) { await load(url: url) }
            ?? .failure(.timedOut(seconds: Int(timeout.rounded())))
    }

    private static func load(url: URL) async -> Result<MediaInfo, MediaProbeError> {
        let asset = AVURLAsset(url: url)
        do {
            let playable = try await asset.load(.isPlayable)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = videoTracks.first else { return .failure(.noVideoTrack) }
            let (decodable, naturalSize, transform, frameRate, timeRange, formats) = try await track.load(
                .isDecodable, .naturalSize, .preferredTransform, .nominalFrameRate, .timeRange, .formatDescriptions)
            let codec = formats.first.map { fourCharacterCode(CMFormatDescriptionGetMediaSubType($0)) } ?? "unknown"
            guard decodable else { return .failure(.notDecodable(codec: codec)) }
            guard playable else { return .failure(.notPlayable) }
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let shown = CGRect(origin: .zero, size: naturalSize).applying(transform)
            let seconds = CMTimeGetSeconds(timeRange.duration)
            return .success(MediaInfo(width: Int(abs(shown.width).rounded()), height: Int(abs(shown.height).rounded()),
                                      codec: codec, frameRate: Double(frameRate),
                                      duration: seconds.isFinite ? seconds : 0, hasAudio: !audioTracks.isEmpty))
        } catch {
            return .failure(.cannotOpen(error.localizedDescription))
        }
    }
}

/// A media file that is known to play: either the original or its remuxed copy.
public struct PreparedMedia: Equatable, Sendable {
    public let original: URL
    public let playback: URL
    public let remuxed: Bool
    public let info: MediaInfo
}

public struct MediaPrepareError: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
}

/// Decides how a media file gets played: directly when AVFoundation can open it, otherwise through
/// a remuxed copy, otherwise not at all (with the reason).
public struct MediaPreparer: Sendable {
    public let remuxer: Remuxer
    public let probeTimeout: TimeInterval

    /// Shortest video the agent shows. Anything below is a still picture in a video container (a
    /// JPEG copied into MP4 lasts one frame) and would restart many times per second.
    public static let minimumDuration: TimeInterval = 0.5

    public init(remuxer: Remuxer, probeTimeout: TimeInterval = TimeLimits.probe) {
        self.remuxer = remuxer
        self.probeTimeout = probeTimeout
    }

    /// The reason to refuse a file whose video is too short to be a video, or nil.
    static func refusalForDuration(_ info: MediaInfo) -> String? {
        guard info.duration < minimumDuration else { return nil }
        return String(format: "its video lasts only %.2f s, so it is a still image or a single frame, not a video "
            + "(the agent needs at least %.1f s)", info.duration, minimumDuration)
    }

    public func prepare(_ media: URL, keep: Set<String> = []) async -> Result<PreparedMedia, MediaPrepareError> {
        let name = media.lastPathComponent
        func refuse(_ reason: String) -> Result<PreparedMedia, MediaPrepareError> {
            .failure(MediaPrepareError(description: "cannot play \(name): \(reason)"))
        }

        let directFailure: MediaProbeError
        switch await MediaProbe.probe(url: media, timeout: probeTimeout) {
        case .success(let info):
            if let reason = Self.refusalForDuration(info) { return refuse(reason) }
            return .success(PreparedMedia(original: media, playback: media, remuxed: false, info: info))
        case .failure(let error):
            directFailure = error
        }
        // A file that does not answer AVFoundation would keep ffmpeg waiting as well.
        if case .timedOut = directFailure { return refuse("\(directFailure)") }

        // One time budget for all ffmpeg work of this request.
        let deadline = Date().addingTimeInterval(remuxer.timeout)
        // An MP4 that is already known to carry the refused HEVC tag is retagged straight away. For
        // Matroska the codec is only known after the first copy, which is then made a second time.
        var videoTag: String? = directFailure == .notDecodable(codec: RemuxCache.refusedHEVCTag) ? RemuxCache.hevcTag : nil
        while true {
            let remuxed: RemuxResult
            do {
                remuxed = try await remuxer.remux(source: media, keep: keep, videoTag: videoTag, deadline: deadline)
            } catch let error as RemuxError {
                return refuse("\(directFailure); \(error)")
            } catch {
                return refuse("\(directFailure); \(error.localizedDescription)")
            }

            switch await MediaProbe.probe(url: remuxed.url, timeout: probeTimeout) {
            case .success(let info):
                if let reason = Self.refusalForDuration(info) {
                    remuxer.discard(remuxed.url)
                    return refuse(reason)
                }
                return .success(PreparedMedia(original: media, playback: remuxed.url, remuxed: true, info: info))
            case .failure(.notDecodable(codec: RemuxCache.refusedHEVCTag)) where videoTag == nil:
                remuxer.discard(remuxed.url)
                videoTag = RemuxCache.hevcTag
            case .failure(let error):
                // Do not keep a copy that cannot be played.
                remuxer.discard(remuxed.url)
                return refuse("\(directFailure); after remuxing to MP4: \(error). Transcoding is not implemented")
            }
        }
    }
}
