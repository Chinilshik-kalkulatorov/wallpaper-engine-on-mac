import AppKit
import Darwin
import DriftglassCore
import LibraryKit

// Driftglass: the window application. The wallpaper itself is drawn by the agent, a launchd job
// that keeps running after this window is closed.
//
//   Driftglass                      the application
//   Driftglass --selftest <folder>  drive every control without showing anything; exit 0 or 1
//   Driftglass --version
//   Driftglass --show <place>       installed | workshop | screensaver | monitors | settings: the window opens there;
//                                   a running instance is handed the place and comes forward
//   Driftglass --quit-window        a running instance closes its window and ends (the wallpapers keep
//                                   playing); without one nothing is started
//   Driftglass --steam-row-reset    1.1.1, the keeper's word: Steam took the button «ЗАПУСТИТЬ» away
//                                   while the client runs. A running instance is handed it and comes
//                                   forward; without one only the panel shows (no window, no agent)
//   Driftglass -control <command>   Wallpaper Engine's command line: pause, play, stop, mute, unmute,
//                                   nextWallpaper, closeWallpaper, openWallpaper -file, openPlaylist
//                                   -playlist, openProfile -profile, applyProperties -properties
//                                   RAW~(…)~END, getWallpaper; -monitor N or -location; exit 0, 1, 2, 64
//   Driftglass --workshop-rules     print the content rule list of the tab «Мастерская» (JSON) and end;
//                                   tools/app-workshop-look.swift tries it on the real pages
//
// Arguments it does not know are recorded in the launch log and otherwise ignored: Steam may pass
// its own.

let launchArguments = Array(CommandLine.arguments.dropFirst())
if launchArguments.contains("--version") {
    print("Driftglass \(appVersionText)")
    exit(0)
}
if launchArguments.contains("--workshop-rules") {
    print(WorkshopSite().contentRulesJSON)
    exit(0)
}

// Round 3 of 1.0.0: `-control <command>`, Wallpaper Engine's command line (ControlCommand.swift).
// It talks to the running wallpapers and ends: no window, no instance lock, nothing is started.
switch ControlCommand.parse(launchArguments) {
case .none:
    break
case .usage(let text):
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(ControlCommand.Exit.usage)
case .command(let command):
    let environment = ProcessInfo.processInfo.environment
    let paths = AppPaths.resolve(environment: environment)
    let controlModel = AppModel(paths: paths, transport: SocketAgentClient(socketPath: paths.socket.path), jobs: CommandLineJobs(),
                                library: LibraryService(environment: .standard(paths: paths, environment: environment)))
    Task { @MainActor in
        let outcome = await ControlRunner(model: controlModel).run(command)
        if let output = outcome.output { print(output) }
        if let error = outcome.error { FileHandle.standardError.write(Data((error + "\n").utf8)) }
        exit(outcome.code)
    }
    dispatchMain()
}

var selfTestOutput: URL?
if let index = launchArguments.firstIndex(of: "--selftest") {
    guard index + 1 < launchArguments.count else {
        FileHandle.standardError.write(Data("usage: Driftglass --selftest <output folder>\n".utf8))
        exit(64)
    }
    selfTestOutput = URL(fileURLWithPath: launchArguments[index + 1]).standardizedFileURL
}

let launchEnvironment = ProcessInfo.processInfo.environment
var resolvedPaths = AppPaths.resolve(environment: launchEnvironment)
var selfTestOwnsDirectory = false
if selfTestOutput != nil {
    // The self-test never works in the real folder and never uses the label of the real job.
    guard let made = SelfTest.makePaths(resolved: resolvedPaths, environment: launchEnvironment) else {
        FileHandle.standardError.write(Data("Driftglass: cannot create a throw-away run-time directory\n".utf8))
        exit(1)
    }
    selfTestOwnsDirectory = made.created
    resolvedPaths = made.paths
}
let appPaths = resolvedPaths

do {
    try appPaths.prepare()
} catch {
    FileHandle.standardError.write(Data("Driftglass: \(error)\n".utf8))
}

// The launch record comes first, before anything can go wrong: it is what tells us how Steam
// starts the application.
let launchLog = LaunchLog(url: appPaths.launchLog)
launchLog.append([Text.logLaunchHeader(version: appVersionText, system: ProcessInfo.processInfo.operatingSystemVersionString)]
    + LaunchFactsCollector.collect().lines())

// One application per folder. A second start hands over to the first and ends.
// What the command line asks for (increment 11): a place to show, or to close the window.
let launchRequest = LaunchRequest.parse(launchArguments)
let instanceLock = InstanceLock(path: appPaths.instanceLock.path)
if !instanceLock.acquire() {
    let holder = instanceLock.holder()
    launchLog.append([Text.logHandOver(holder)])
    // The running instance is handed what was asked for: the place, or the request to close.
    var handOver: [String: Any] = ["pid": Int(getpid())]
    for (key, value) in launchRequest.handOver { handOver[key] = value }
    DistributedNotificationCenter.default().postNotificationName(
        AppDelegate.showNotification, object: appPaths.supportDirectory.path,
        userInfo: handOver, deliverImmediately: true)
    // Steam's «ЗАКРЫТЬ» must not bring the window forward on its way out.
    if selfTestOutput == nil, !launchRequest.bringsNothingForward, let holder, let running = NSRunningApplication(processIdentifier: holder) {
        running.activate(options: [.activateAllWindows])
    }
    exit(selfTestOutput == nil ? 0 : 1)
}
if launchRequest.quitWindow, selfTestOutput == nil {
    // Nobody to close: nothing is started, no window, no agent.
    launchLog.append([Text.logQuitWindowNobody])
    exit(0)
}
if let unknown = launchRequest.unknownPlace { launchLog.append([Text.logUnknownPlace(unknown)]) }

let jobLabel = JobLabel.resolve(paths: appPaths, environment: launchEnvironment)
// The agent a self-test run starts keeps its wallpaper windows below the system's desktop picture
// (the agent's test hook, handed over through the launchd job): the test wallpapers are not seen
// on the desktop. A normal run never asks for it.
let jobManager = AgentJobManager(paths: appPaths, agentPath: AgentLocator.agentPath(paths: appPaths, environment: launchEnvironment),
                                 label: jobLabel, hiddenWindows: selfTestOutput != nil)
// The library: the real one below the application's folder, or, for the self-test, a temporary
// one with a fake Steam tree and a stubbed Web API (it never reads the real Steam folder and
// never reaches the network; the one exception is the look at the real Workshop pages that a
// developer asks for by hand with DRIFTGLASS_SELFTEST_WORKSHOP=live).
let libraryEnvironment = selfTestOutput == nil
    ? LibraryEnvironment.standard(paths: appPaths, environment: launchEnvironment)
    : SelfTestWorld.environment(paths: appPaths, liveWorkshop: launchEnvironment[SelfTest.workshopVariable] == "live")
let agentSocket = SocketAgentClient(socketPath: appPaths.socket.path)
// 1.1.1 touch-up: Steam's «ЗАКРЫТЬ» with no window open (the launcher stood for the wallpapers
// alone): the wallpapers stop, nothing opens. Not while the program itself restarts Steam.
if launchRequest.steamClose, selfTestOutput == nil {
    // Review fix: Steam may end the launcher's whole group while it quits; the stop it began
    // runs to its end, and the keeper starts the wallpapers again when it was Steam quitting.
    signal(SIGTERM, SIG_IGN)
    signal(SIGINT, SIG_IGN)
    signal(SIGHUP, SIG_IGN)
    if SteamRowAttach.restartUnderWay(in: appPaths.supportDirectory) {
        launchLog.append([Text.logSteamCloseDuringRestart])
    } else {
        launchLog.append([Text.logSteamCloseNoWindow])
        // Review fix: the mark only when wallpapers really play (a later quit of Steam must not
        // start wallpapers he had stopped).
        if jobManager.loaded()?.isRunning == true { SteamRowAttach.markCloseStopped(in: appPaths.supportDirectory) }
        do {
            _ = try jobManager.stop()
        } catch {
            launchLog.append([Text.logSteamCloseStopFailed("\(error)")])
        }
    }
    exit(0)
}
// A self-test run talks to the bundled agent through a transport that can be switched to a
// stand-in of the increment 4 contract (SelfTestAgent.swift); a normal run talks to the socket.
let selfTestAgent: SelfTestAgent? = selfTestOutput == nil ? nil : SelfTestAgent(real: agentSocket)
let agentTransport: any AgentTransport = selfTestAgent.map { $0 as any AgentTransport } ?? agentSocket
let appModel = AppModel(paths: appPaths, transport: agentTransport, jobs: jobManager,
                        library: LibraryService(environment: libraryEnvironment))
// A self-test run must never be heard on this Mac, and it shows wallpapers through the bundle's
// real agent: it keeps the silent default of before. Rule 8 (a wallpaper without a saved choice
// plays at volume 50) is the default of every normal run; the self-test checks it against its
// stand-in agent only (SelfTestRoundOne.swift).
if selfTestOutput != nil { appModel.soundDefault = .silent }
// «Удалить Driftglass…» works on this application's own folder, job, agent and bundle. A self-test
// run gets none of them: it puts a throw-away target of its own in place (SelfTestUninstall.swift).
if selfTestOutput == nil {
    appModel.uninstallTarget = UninstallTarget(paths: appPaths, jobs: jobManager, transport: agentSocket,
                                               application: Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL : nil,
                                               applicationIdentifier: appBundleIdentifier,
                                               // The agent's remover tries a store that is still held 15 times, a second
                                               // apart, and WebKit takes its time: up to three minutes.
                                               runner: SystemCommandRunner(timeout: 180),
                                               trash: Trash.recycle)
}

let application = NSApplication.shared
// The row helper next to the application (increment 11, the amendment): «Перезапустить Steam» and
// «Удалить…» run it; the application itself never writes into a Steam folder. A self-test run
// gets none (it puts a stand-in in), and outside a bundle there is none.
if selfTestOutput == nil {
    let helperPath = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(ProcessSteamRowHelper.executableName)").path
    if Bundle.main.bundleURL.pathExtension == "app", FileManager.default.isExecutableFile(atPath: helperPath) {
        let namedRoot = libraryEnvironment.steamRoot.standardizedFileURL.path == LibraryEnvironment.standard(paths: appPaths, environment: [:]).steamRoot.standardizedFileURL.path
            ? nil : libraryEnvironment.steamRoot
        let helper = ProcessSteamRowHelper(path: helperPath, supportDirectory: appPaths.supportDirectory, steamRoot: namedRoot)
        appModel.steamRowHelper = helper
        appModel.uninstallTarget?.rowHelper = helper
        // 1.1.1: the keeper's service (`driftglass-steamrow service …`, the real label). Only the
        // installed bundle (/Applications/<name>.app) with the real folders manages it; a build
        // anywhere else never installs, removes or asks it.
        if namedRoot == nil, !appPaths.isOverridden, SteamRowCommand.isInstalledHelper(helperPath) {
            let service = ProcessSteamRowService(path: helperPath)
            appModel.steamRowService = service
            appModel.uninstallTarget?.rowService = service
        }
    }
}
// 1.1.0: «Подписаться» and «Отписаться» in one click through the helper next to the application
// (LibraryKit's driftglass-steamugc, which loads the Steam client's own Steamworks library). Only in
// a bundle that carries it; a self-test run puts a scripted one in, and elsewhere Steam's page is
// used as in 1.0.0.
if selfTestOutput == nil, Bundle.main.bundleURL.pathExtension == "app",
   FileManager.default.isExecutableFile(atPath: SteamUGCClient.helperURL(bundle: Bundle.main.bundleURL).path) {
    appModel.steamUGC = SteamUGCClient.inBundle(Bundle.main.bundleURL)
}
let appDelegate = AppDelegate(paths: appPaths, model: appModel, log: launchLog, selfTestOutput: selfTestOutput)
appDelegate.launchRequest = launchRequest
appDelegate.selfTestOwnsDirectory = selfTestOwnsDirectory
application.delegate = appDelegate
// The self-test has no Dock icon and is never activated.
application.setActivationPolicy(selfTestOutput == nil ? .regular : .accessory)
application.run()
