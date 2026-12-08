import AgentCore
import AgentRenderers
import AppKit

// driftglass-agent: the background process that owns the desktop-level wallpaper windows.
// An AppKit accessory application: no Dock icon, never activates, never takes focus.

/// "1.0.0-r2" for a round build, "1.0.0" for the release (`AgentBuild`, AgentCore).
let agentVersion = AgentBuild.text

// A requested stop ends the agent with status 0 from its first statement on: until the
// application loop below takes the two signals over (and ends cleanly: renderers torn down, the
// socket removed), they end the process at once with status 0. Nothing has been started by then
// that would need an orderly end. Without this a SIGTERM in the first tenth of a second ended
// the agent "by signal", which a launchd restart rule counts as a failure. (The handler is not
// written here as a closure on purpose: see `EarlySignals`.)
// The maintenance run `--remove-web-data` is the exception: a signal before its end is not a
// success, so it ends with a line and 128 plus the signal (increment 9).
if WebDataRemoval.isRequested(arguments: CommandLine.arguments) {
    EarlySignals.endRemovalAsInterrupted()
} else {
    EarlySignals.endWithStatusZero()
}

ProcessStats.markStart()
let environment = ProcessInfo.processInfo.environment

let options: AgentOptions
do {
    options = try AgentOptions.parse(Array(CommandLine.arguments.dropFirst()), environment: environment)
} catch {
    FileHandle.standardError.write(Data("driftglass-agent: \(error)\n\n\(AgentOptions.usage)\n".utf8))
    exit(64)
}
if options.showHelp {
    print(AgentOptions.usage)
    exit(0)
}
if options.showVersion {
    print("driftglass-agent \(agentVersion)")
    exit(0)
}

let sceneIdleSeconds: TimeInterval
switch SceneEngines.idleSeconds(option: options.sceneIdleSeconds, environment: environment) {
case .success(let seconds): sceneIdleSeconds = seconds
case .failure(let error):
    FileHandle.standardError.write(Data("driftglass-agent: \(error)\n\n\(AgentOptions.usage)\n".utf8))
    exit(64)
}
let sceneMemoryLimit: UInt64
switch SceneEngines.memoryLimitBytes(environment: environment) {
case .success(let bytes): sceneMemoryLimit = bytes
case .failure(let error):
    FileHandle.standardError.write(Data("driftglass-agent: \(error)\n\n\(AgentOptions.usage)\n".utf8))
    exit(64)
}

// A misspelled order of scene engines is a usage error. (An unknown name in
// DRIFTGLASS_SCENE_ENGINE, which names one engine without fallback, is reported by every scene
// `set` instead, as before.)
if (environment[SceneEngines.engineVariable] ?? "").isEmpty, let problem = SceneEngines.orderProblem(environment: environment) {
    FileHandle.standardError.write(Data("driftglass-agent: \(problem)\n\n\(AgentOptions.usage)\n".utf8))
    exit(64)
}
if let text = environment["DRIFTGLASS_SCENE_SCALE"], !text.isEmpty {
    guard let value = Double(text), value >= 0.5, value <= 1 else {
        FileHandle.standardError.write(Data("driftglass-agent: DRIFTGLASS_SCENE_SCALE needs a number from 0.5 to 1, not \"\(text)\"\n\n\(AgentOptions.usage)\n".utf8))
        exit(64)
    }
}

// A DRIFTGLASS_RUNTIME_DIR that is set but not absolute is refused, not taken for the
// application's own folder (which would make this agent the owner's, the one agent that may
// start the audio helper). Only an agent without --runtime-dir reads the variable.
if options.runtimeDirectory == nil, let problem = RuntimePaths.overrideProblem(environment: environment) {
    FileHandle.standardError.write(Data("driftglass-agent: \(problem)\n\n\(AgentOptions.usage)\n".utf8))
    exit(64)
}
let paths = options.runtimePaths(environment: environment)
do {
    try paths.prepare()
} catch {
    FileHandle.standardError.write(Data("driftglass-agent: cannot use the run-time directory: \(error)\n".utf8))
    exit(1)
}

// Single instance: the lock is held until the process ends.
let instanceLock = SingleInstanceLock(path: paths.lock.path)
do {
    guard try instanceLock.acquire() else {
        if options.removeWebData {
            // Nothing was removed: a failure the caller must see (increment 9; it was status 0).
            FileHandle.standardError.write(Data((WebDataRemoval.lockHeldLine(holder: instanceLock.holderPID()) + "\n").utf8))
            exit(WebDataRemoval.lockHeldStatus)
        }
        let holder = instanceLock.holderPID().map { " (pid \($0))" } ?? ""
        FileHandle.standardError.write(Data("driftglass-agent: another agent is already running\(holder)\n".utf8))
        // Not a failure: status 0, so that a launchd restart rule (KeepAlive with SuccessfulExit
        // false) does not start a third one after it.
        exit(0)
    }
} catch {
    FileHandle.standardError.write(Data("driftglass-agent: \(error)\n".utf8))
    exit(1)
}

// Maintenance run: the lock above makes sure no agent is using this run-time directory.
// Status 0 only when every store the index lists was removed; see `WebDataRemoval`.
if options.removeWebData {
    Task { @MainActor in
        func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }
        if let problem = WebDataStores.indexProblem(index: paths.webStoreIndex) {
            FileHandle.standardError.write(Data((WebDataRemoval.unreadableIndexLine(problem) + "\n").utf8))
            exit(WebDataRemoval.incompleteStatus)
        }
        let recorded = WebDataStores.recorded(index: paths.webStoreIndex)
        say(WebDataRemoval.startLine(recorded: recorded.count))
        let delay = WebDataRemoval.testDelay(environment: environment)
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        // WebKit refuses to remove a store that a process still holds, and the helpers of an
        // agent that has just quit let go of their stores a few seconds later (measured: two of
        // three stores were refused 2 s after `quit`). So a refused store is tried again for a while.
        // Each key counts once (`WebDataRemoval.Tally`).
        var tally = WebDataRemoval.Tally()
        var failed: [String: String] = [:]
        for attempt in 1...15 {
            let result = await WebDataStores.removeAll(index: paths.webStoreIndex)
            tally.add(result.removed)
            failed = result.failed
            if failed.isEmpty || attempt == 15 { break }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        for key in tally.removed { say("removed the web storage of \(key)") }
        for (key, reason) in failed.sorted(by: { $0.key < $1.key }) {
            FileHandle.standardError.write(Data("driftglass-agent: the web storage of \(key) was not removed: \(reason)\n".utf8))
        }
        if failed.isEmpty {
            // The compiled rule list and the index itself.
            try? FileManager.default.removeItem(at: paths.webCache)
            // And the folders WebKit made for the stores, when nothing else is in them.
            let folders = WebDataStores.webKitFolders(processName: ProcessInfo.processInfo.processName,
                                                      home: FileManager.default.homeDirectoryForCurrentUser,
                                                      temporary: FileManager.default.temporaryDirectory)
            for folder in WebDataStores.removeEmptyFolders(folders) { say("removed the empty folder \(folder.path)") }
        }
        let keys = Set(recorded.keys)
        let status = tally.isComplete(recorded: keys, lastFailures: failed.count) ? WebDataRemoval.removedStatus : WebDataRemoval.incompleteStatus
        // The end is reached: from here a signal ends the process with this status.
        EarlySignals.endRemovalWith(status: status)
        say(WebDataRemoval.summaryLine(removed: tally.removedCount(of: keys), recorded: recorded.count))
        let endDelay = WebDataRemoval.testEndDelay(environment: environment)
        if endDelay > 0 { try? await Task.sleep(nanoseconds: UInt64(endDelay * 1_000_000_000)) }
        exit(status)
    }
    RunLoop.main.run()
    exit(1)
}

let log = FileLog(url: paths.log, echoToStandardError: options.verbose)
log.write("agent \(agentVersion) starting, pid \(getpid()), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")

// Must happen before any asset is opened.
MediaProbe.registerSupplementalDecoders()

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller: AgentController
    let log: FileLog

    init(controller: AgentController, log: FileLog) {
        self.controller = controller
        self.log = log
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try controller.start()
        } catch {
            log.write("cannot start: \(error)")
            FileHandle.standardError.write(Data("driftglass-agent: cannot start: \(error)\n".utf8))
            controller.shutdown(clean: false)
            exit(1)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        controller.shutdown()
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let controller = AgentController(options: options, paths: paths, log: log, environment: environment,
                                 sceneIdleSeconds: sceneIdleSeconds, sceneMemoryLimit: sceneMemoryLimit)
let delegate = AppDelegate(controller: controller, log: log)
application.delegate = delegate

// From here on SIGTERM and SIGINT end the agent cleanly: players torn down, socket removed,
// helpers ended. The sources are made first and the early handlers replaced afterwards, so that
// there is no moment in which a signal has neither: a source sees a signal that arrives after it
// was made, also one whose disposition is "ignore".
let signalSources = [SIGTERM, SIGINT].map { number -> DispatchSourceSignal in
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        MainActor.assumeIsolated {
            log.write("received signal \(number)")
            NSApp.terminate(nil)
        }
    }
    source.resume()
    return source
}
signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)

application.run()
