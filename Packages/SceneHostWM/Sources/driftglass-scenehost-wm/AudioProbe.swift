import CWallpaperMachine
import Foundation
import SceneHostAudio

/// `driftglass-scenehost-wm --audio-probe <source> [--blocks <n>]`: feeds the engine's audio
/// analysis with a synthetic source, without a scene, a window or any audio device, and prints
/// as one JSON object the 128 values the engine computes for each of `n` successive blocks of
/// 1600 frames (33.3 ms at 48 kHz), and whether it took the input as stereo. For the agent's own
/// analysis to compare against (contract of increment 6, "Analysis").
///
/// Output:
/// ```
/// {"engine":"wm","engineVersion":"a27c032+driftglass.6","source":"tone:95@-12","sampleRate":48000,
///  "blockFrames":1600,"stereo":true,"clamped":true,
///  "blocks":[{"generation":1,"bins":[...128 numbers: left 0-63, right 64-127...]}, ...]}
/// ```
/// `clamped`: the values are read through `owe_audio_current_spectrum_128`, which clamps each to
/// 0...1 (the engine's own scene values may lie a little above 1 for a full-scale tone).
enum AudioProbe {
    static let blockFrames = 1600
    static let usage = """
          --audio-probe <source> [--blocks <n>]
                                         no host: feed the engine's audio analysis with a synthetic source
                                         (tone:<Hz>[+<Hz>...][@<dBFS>], sweep[@<dBFS>], file:<WAV>) and print
                                         as JSON the 128 values it computes for n (default 6, 1 to 300)
                                         successive 33 ms blocks, and whether it took them as stereo
        """

    static func run(_ arguments: [String]) -> Never {
        func fail(_ text: String) -> Never {
            FileHandle.standardError.write(Data("driftglass-scenehost-wm: \(text)\n".utf8))
            exit(64)
        }
        guard arguments.count >= 2 else { fail("--audio-probe needs a source") }
        let text = arguments[1]
        var blocks = 6
        var index = 2
        while index < arguments.count {
            switch arguments[index] {
            case "--blocks":
                guard index + 1 < arguments.count, let count = Int(arguments[index + 1]), (1...300).contains(count) else {
                    fail("--blocks needs a number from 1 to 300")
                }
                blocks = count
                index += 2
            default:
                fail("unknown argument \(arguments[index])")
            }
        }
        let source: AudioTestSource
        do {
            let signal = try AudioTestSignal.parse(text)
            guard signal != .off else { fail("--audio-probe needs a source that makes sound") }
            source = try AudioTestSource(signal: signal, sampleRate: WMHost.analysisRate)
        } catch {
            fail("--audio-probe: \(error)")
        }
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: blockFrames * 2)
        defer { samples.deallocate() }
        var bins = [Float](repeating: 0, count: 128)
        var last: UInt64 = 0
        _ = owe_audio_current_spectrum_128(&bins, 128, &last)
        var results: [[String: Any]] = []
        for _ in 0..<blocks {
            source.render(into: samples, frames: blockFrames)
            guard owe_audio_submit_frames(UInt32(WMHost.analysisRate), UInt32(blockFrames), samples) == 0 else {
                fail("the engine refused the frames: \(owe_last_error().map { String(cString: $0) } ?? "no reason given")")
            }
            // The analysis runs on the engine's own thread: wait for its next spectrum.
            let deadline = Date().addingTimeInterval(2)
            var generation = last
            while Date() < deadline {
                _ = owe_audio_current_spectrum_128(&bins, 128, &generation)
                if generation != last { break }
                usleep(500)
            }
            guard generation != last else { fail("the engine published no spectrum within 2 s") }
            last = generation
            results.append(["generation": generation, "bins": bins.map { Double($0) }])
        }
        let document: [String: Any] = [
            "engine": WMHost.engineName, "engineVersion": WMHost.engineVersion, "source": text,
            "sampleRate": WMHost.analysisRate, "blockFrames": blockFrames,
            "stereo": owe_audio_spectrum_is_stereo() == 1, "clamped": true, "blocks": results,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]) else {
            fail("the answer could not be written as JSON")
        }
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
        exit(0)
    }
}
