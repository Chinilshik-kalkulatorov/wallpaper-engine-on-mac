import AppKit
import AudioCapture
import AudioCore
import Foundation
import SceneHostAudio

// driftglass-audio: the audio helper of Driftglass, the executable of
// `Driftglass.app/Contents/Helpers/Driftglass Audio.app` (docs/02-architecture.md, "Agent:
// audio response").
//
// Why an application and not a part of the agent: macOS attributes a privacy request to the
// "responsible code" of a process. A tool run by launchd (the agent) is its own responsible
// code with no bundle to name in the prompt, and command-line tools are reported to get
// silence instead of the system-audio prompt. An application started through LaunchServices is
// its own responsible code, so this helper asks for the permission under its own name and
// stable signature, and holds it. The agent starts it with `NSWorkspace.openApplication`,
// never as its own child.
//
// It runs as an accessory application without windows (`LSUIElement` in its Info.plist, and
// the accessory activation policy here), takes no focus and shows nothing but the system's own
// prompt.

/// A small log next to the ring (`helper.log`, cut at 256 KiB), because an application started
/// through LaunchServices has no standard error anybody reads.
final class HelperLog: @unchecked Sendable {
    private let url: URL?
    private let queue = DispatchQueue(label: "driftglass.audio.log")

    init(directory: URL?) {
        url = directory?.appendingPathComponent("helper.log")
    }

    func write(_ text: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) [\(getpid())] \(text)\n"
        FileHandle.standardError.write(Data(line.utf8))
        guard let url else { return }
        queue.async {
            if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 262_144 {
                try? FileManager.default.removeItem(at: url.appendingPathExtension("1"))
                try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("1"))
            }
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        }
    }
}

let arguments: HelperArguments
do {
    arguments = try HelperArguments.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data("driftglass-audio: \(error)\n\(HelperArguments.usage)\n".utf8))
    exit(64)
}

let files = AudioFiles(ring: arguments.ring)
try? files.prepare()
let helperLog = HelperLog(directory: files.directory)

/// One capture helper per directory: a second one (an agent that started again while the old
/// helper was ending) waits up to 2 s for the lock, then leaves.
var lockDescriptor: Int32 = -1
if arguments.mode == .capture {
    lockDescriptor = open(files.lock.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    var locked = lockDescriptor >= 0 && flock(lockDescriptor, LOCK_EX | LOCK_NB) == 0
    let deadline = Date().addingTimeInterval(2)
    while !locked, lockDescriptor >= 0, Date() < deadline {
        usleep(100_000)
        locked = flock(lockDescriptor, LOCK_EX | LOCK_NB) == 0
    }
    guard locked else {
        helperLog.write("another audio helper holds \(files.lock.path); this one ends")
        exit(0)
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)

/// Kept for the life of the process.
nonisolated(unsafe) var runtime: HelperRuntime?

MainActor.assumeIsolated {
    let mode = arguments.mode
    let permission = PermissionAccess(mode: mode, functions: TCCFunctions.load())
    // The ring the agent made (`<run-time directory>/audio/pcm.ring`). The frames go into it,
    // and the wanted flag and this helper's state pass through its header. Without it (the
    // agent could not make it) the helper still reports through the files, and its frames are
    // only counted.
    var ring: AudioRingFile?
    do {
        ring = try AudioRingFile.openForWriting(at: arguments.ring.path)
    } catch {
        helperLog.write("the audio ring \(arguments.ring.path) cannot be opened for writing: \(error); the frames are only counted")
    }
    let link = RingHelperLink(files: files, ring: ring, mode: mode)
    let clock = MainQueueClock()
    var engine: CaptureEngine?
    var meter: PCMMeter?
    if mode == .capture {
        let counting = PCMMeter(next: ring.map { RingSink(file: $0) })
        meter = counting
        engine = CaptureEngine(backend: CoreAudioTap(), sink: counting, clock: clock,
                               permission: { permission.preflight() }, log: { helperLog.write($0) })
    }
    let made = HelperRuntime(arguments: arguments, link: link, engine: engine, meter: meter, permission: permission,
                                clock: clock, processes: SystemProcessWatcher(),
                                exit: { status in
                                    // The log queue is drained before the process goes.
                                    helperLog.write("exit \(status)")
                                    usleep(50_000)
                                    exit(status)
                                },
                                log: { helperLog.write($0) })
    runtime = made
    made.start()
}

signal(SIGTERM, SIG_IGN)
let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
terminate.setEventHandler {
    MainActor.assumeIsolated {
        runtime?.finish("SIGTERM", status: 0)
    }
}
terminate.resume()

application.run()
