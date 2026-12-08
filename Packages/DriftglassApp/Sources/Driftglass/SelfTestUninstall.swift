import AppKit
import Darwin
import DriftglassCore

/// The part of the self-test that runs «Удалить Driftglass…» (increment 8) through the real sheet,
/// the real question and the real removal code, against throw-away worlds only: a support folder,
/// a "start at login" folder, a launchd label and a copy of a test bundle, all inside the
/// self-test's own run-time directory. The application's own folder, label and bundle are never
/// the target (main.swift gives a self-test run no target of its own), and neither are
/// `/Applications`, `~/Library/Application Support/Driftglass` or `local.driftglass.agent`.
///
/// Two worlds: A with the library switch off (the library stays), B with it on (the folder goes).
/// With `realLaunchd` (the whole self-test of the bundle) world A loads a real launchd job with a
/// label of its own that runs the bundled agent with its run-time directory in the world (hidden
/// windows, no menu-bar item), so the unloading, the end of the agent and the removal of the
/// files it really wrote are proven; world B, and both worlds of `DRIFTGLASS_SELFTEST_ONLY=uninstall`,
/// use a launchd stand-in in memory (no process, no job, nothing macOS shows).
///
/// Two things are stand-ins in every run: the Trash (the bundle is moved into a folder of the
/// world, so nothing lands in the owner's Trash) and the agent's remover of web storage, whose
/// command line is recorded and answered as the agent answers it. The real remover would take
/// away the empty folders WebKit keeps for every `driftglass-agent` process (`~/Library/WebKit/driftglass-agent`,
/// `$TMPDIR/driftglass-agent/WebKit/…`), which lie outside the world and are shared with the
/// owner's agent; it is the agent's own tested code.
@MainActor
final class UninstallCheck {
    private unowned let delegate: AppDelegate
    private let window: MainWindowController
    private let output: URL
    private let check: (String, Bool, String) -> Void
    private let skip: (String, String) -> Void
    private let recordPicture: (String) -> Void
    private var pictureCount = 0

    init(delegate: AppDelegate, window: MainWindowController, output: URL, check: @escaping (String, Bool, String) -> Void,
         skip: @escaping (String, String) -> Void, recordPicture: @escaping (String) -> Void) {
        self.delegate = delegate
        self.window = window
        self.output = output
        self.check = check
        self.skip = skip
        self.recordPicture = recordPicture
    }

    private var model: AppModel { delegate.model }

    private func settle() async {
        await model.waitUntilIdle()
        window.render()
        // Drawn also after the removal closed the sheet, for its last picture.
        window.uninstallSheet?.panel.update(model.uninstallView)
        window.uninstallSheet?.fit()
        window.uninstallSheet?.panel.layoutSubtreeIfNeeded()
    }

    private func picture(_ name: String) {
        guard let panel = window.uninstallSheet?.panel else { return }
        pictureCount += 1
        let file = String(format: "uninstall-%02d-%@.png", pictureCount, name)
        if OffscreenPicture.write(panel, to: output.appendingPathComponent(file)) {
            recordPicture(file)
        } else {
            check("picture \(name)", false, "the sheet could not be drawn into a file")
        }
    }

    /// `agentProgram`: the bundled agent for a real job; nil runs both worlds with the stand-in.
    func run(realLaunchd: Bool, agentProgram: String?) async {
        let previousConfirm = window.confirm
        let previousInterceptor = delegate.terminationInterceptor
        defer {
            window.confirm = previousConfirm
            delegate.terminationInterceptor = previousInterceptor
            model.uninstallTarget = nil
            window.closeUninstall()
        }
        let ownBefore = jobManager.loaded()
        check("uninstall: a self-test run has no removal target of its own", model.uninstallTarget == nil,
              "main.swift sets the target only for a run without --selftest")
        await world(name: "ua", includeLibrary: false, realLaunchd: realLaunchd, agentProgram: agentProgram)
        await world(name: "ub", includeLibrary: true, realLaunchd: false, agentProgram: nil)
        let ownAfter = jobManager.loaded()
        check("uninstall: the self-test's own job was not touched", (ownBefore == nil) == (ownAfter == nil) && ownBefore?.pid == ownAfter?.pid,
              "\(jobManager.target): \(ownBefore == nil ? "not loaded" : "loaded") before, \(ownAfter == nil ? "not loaded" : "loaded") after")
        check("uninstall: the application's own folder and log were left alone", !delegate.logStopped && !model.frozenForRemoval
                && FileManager.default.fileExists(atPath: delegate.paths.launchLog.path),
              delegate.paths.supportDirectory.path)
    }

    // MARK: - One world

    private struct World {
        let root: URL
        let paths: AppPaths
        let neighbour: URL
        let template: URL
        let bundle: URL
        let foreignBundle: URL
        let trash: URL
        let otherLoginFile: URL
    }

    /// An entry of world A's support folder that Driftglass never makes: it must stay, with its content.
    static let foreignName = "someone-else.txt"

    private func makeWorld(_ name: String, realAgent: Bool, foreign: Bool) -> World? {
        let root = delegate.paths.supportDirectory.appendingPathComponent(name, isDirectory: true)
        let support = root.appendingPathComponent("Driftglass", isDirectory: true)
        let login = root.appendingPathComponent("LaunchAgents", isDirectory: true)
        let world = World(root: root, paths: AppPaths(supportDirectory: support, isOverridden: true, loginAgentsDirectory: login),
                          neighbour: root.appendingPathComponent("neighbour", isDirectory: true),
                          template: root.appendingPathComponent("template/Driftglass.app", isDirectory: true),
                          bundle: root.appendingPathComponent("bundle/Driftglass.app", isDirectory: true),
                          foreignBundle: root.appendingPathComponent("foreign/Other.app", isDirectory: true),
                          trash: root.appendingPathComponent("Trash", isDirectory: true),
                          otherLoginFile: login.appendingPathComponent("com.example.other.plist"))
        let manager = FileManager.default
        func write(_ relative: String, _ text: String, in folder: URL) throws {
            let url = folder.appendingPathComponent(relative)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func bundleTemplate(_ url: URL, identifier: String) throws {
            try write("Contents/Info.plist", """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0"><dict><key>CFBundleIdentifier</key><string>\(identifier)</string>
                <key>CFBundleExecutable</key><string>Driftglass</string></dict></plist>
                """, in: url)
            try write("Contents/MacOS/Driftglass", "a stand-in, never run\n", in: url)
            try write("Contents/Helpers/driftglass-agent", "a stand-in, never run\n", in: url)
        }
        do {
            try? manager.removeItem(at: root)
            try manager.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.createDirectory(at: login, withIntermediateDirectories: true)
            try manager.createDirectory(at: world.trash, withIntermediateDirectories: true)
            try write("keep.txt", "outside the support folder\n", in: world.neighbour)
            try write("inner/also.txt", "outside too\n", in: world.neighbour)
            try write("com.example.other.plist", "not ours\n", in: login)
            try bundleTemplate(world.template, identifier: appBundleIdentifier)
            try bundleTemplate(world.foreignBundle, identifier: "com.example.other")
            // The bundle that goes to the Trash is a copy of the test bundle.
            try manager.createDirectory(at: world.bundle.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: world.template, to: world.bundle)
            // What the agent and the application keep in the folder. A real agent writes its own
            // socket, lock, log and state; the stand-in run gets stand-ins of them.
            if !realAgent {
                for file in [world.paths.socket, world.paths.agentLock, world.paths.agentLog, world.paths.agentState, world.paths.agentRuns] {
                    try Data("stand-in\n".utf8).write(to: file)
                }
                try Data("rotated\n".utf8).write(to: URL(fileURLWithPath: world.paths.agentLog.path + ".1"))
                try Data("{}".utf8).write(to: support.appendingPathComponent("." + world.paths.agentState.lastPathComponent + ".4242.tmp"))
            }
            for file in [world.paths.instanceLock, world.paths.launchLog, world.paths.agentJobLog] { try Data("stand-in\n".utf8).write(to: file) }
            try write("remux/clip.mp4", String(repeating: "m", count: 4096), in: world.paths.cacheDirectory)
            try write("scenehost/wm/shader.bin", String(repeating: "s", count: 2048), in: world.paths.cacheDirectory)
            try manager.createDirectory(at: world.paths.webStoreIndex.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{"version":1,"stores":{}}"#.utf8).write(to: world.paths.webStoreIndex)
            try write("scene/stock-beach/storage.json", "{}", in: world.paths.storageDirectory)
            try write("pcm.ring", String(repeating: "r", count: 8192), in: world.paths.audioDirectory)
            try write("helper.log", "stand-in\n", in: world.paths.audioDirectory)
            try write("hosts/README", "a folder the agent only reads\n", in: support)
            try write("library.sqlite", String(repeating: "l", count: 16384), in: world.paths.libraryRoot)
            try write("items/100/project.json", #"{"type":"video","file":"a.mp4","title":"Selftest"}"#, in: world.paths.libraryRoot)
            // Symbolic links that point out of the folder: removed themselves, never followed.
            try manager.createSymbolicLink(at: world.paths.cacheDirectory.appendingPathComponent("escape"), withDestinationURL: world.neighbour)
            try manager.createSymbolicLink(at: world.paths.storageDirectory.appendingPathComponent("link-out"),
                                           withDestinationURL: world.neighbour.appendingPathComponent("keep.txt"))
            // A file that is not Driftglass's: it stays, and so does the folder.
            if foreign { try write(Self.foreignName, "not Driftglass's\n", in: support) }
            return world
        } catch {
            check("uninstall world \(name)", false, "could not be written: \(error)")
            return nil
        }
    }

    private func world(name: String, includeLibrary: Bool, realLaunchd: Bool, agentProgram: String?) async {
        let label = "\(jobManager.job.label)-\(name)"
        let real = realLaunchd && agentProgram != nil
        guard let world = makeWorld(name, realAgent: real, foreign: !includeLibrary) else { return }
        defer { try? FileManager.default.removeItem(at: world.root) }
        let support = world.paths.supportDirectory
        let tag = "uninstall \(name) (\(includeLibrary ? "with the library" : "library stays"), \(real ? "real launchd job" : "launchd stand-in"))"
        if real, world.paths.socket.path.utf8.count > 100 {
            skip(tag, "the socket path would be \(world.paths.socket.path.utf8.count) bytes long")
            return
        }
        check("\(tag): the throw-away world", label != JobLabel.real && label.hasPrefix(JobLabel.real + ".")
                && support.path.hasPrefix(delegate.paths.supportDirectory.path + "/") && world.paths.isOverridden
                && !support.path.hasPrefix(AppPaths.resolve(environment: [:]).supportDirectory.path) && !world.bundle.path.hasPrefix("/Applications/"),
              "label \(label); folder \(support.path)")

        // launchd: the real one through a recorder, or the stand-in.
        let standIn = StandInLaunchd()
        let launchd = RecordingRunner(inner: real ? SystemCommandRunner() : standIn)
        let program: String
        if real, let agentProgram {
            program = agentProgram
        } else {
            program = world.root.appendingPathComponent("agent-stand-in/driftglass-agent").path
            try? FileManager.default.createDirectory(at: URL(fileURLWithPath: program).deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data("#!/bin/sh\nexit 0\n".utf8).write(to: URL(fileURLWithPath: program))
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program)
        }
        let jobs = AgentJobManager(job: AgentJobDescription.make(paths: world.paths, agentPath: program, label: label, hiddenWindows: true),
                                   descriptionFile: world.paths.jobDescription(label: label),
                                   loginFile: world.paths.loginJobDescription(label: label), domain: jobManager.domain, runner: launchd)
        let socket = SocketAgentClient(socketPath: world.paths.socket.path)
        let transport: any AgentTransport = real ? socket : StandInAgent(launchd: standIn, target: jobs.target)
        defer {
            // Whatever happened, no job of the world is left loaded.
            if jobs.loaded() != nil { _ = try? jobs.stop() }
        }
        do {
            _ = try jobs.ensureRunning()
            try jobs.setLoginItem(true)
        } catch {
            check("\(tag): the job is loaded", false, "\(error)")
            return
        }
        var agentPid: Int32?
        if real {
            for _ in 0..<100 {
                if let reply = try? socket.send(.status, timeout: 2), let state = reply.state {
                    agentPid = state.pid
                    check("\(tag): the world's agent runs with hidden windows", state.level?.contains("test hook") == true,
                          "pid \(state.pid ?? 0), level \(state.level ?? "?")")
                    break
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            check("\(tag): the world's agent answers", agentPid != nil, world.paths.socket.path)
            guard agentPid != nil else { return }
        }
        let outsideBefore = [world.neighbour, world.template, world.foreignBundle].map(SelfTestWorld.fingerprint)
        let libraryBefore = SelfTestWorld.fingerprint(world.paths.libraryRoot)
        let foreignFile = support.appendingPathComponent(Self.foreignName)
        let foreignBefore = try? Data(contentsOf: foreignFile)
        let otherLoginBefore = try? Data(contentsOf: world.otherLoginFile)

        // The web remover and the Trash: recorded.
        let remover = StandInRemover()
        let trashed = TrashRecorder(trash: world.trash)
        func target(application: URL) -> UninstallTarget {
            // The home folder of the world: the survey looks for what macOS keeps for Driftglass
            // outside the support folder there, not in the owner's.
            UninstallTarget(paths: world.paths, jobs: jobs, transport: transport, application: application, applicationIdentifier: appBundleIdentifier,
                            runner: remover, trash: { url in try await trashed.move(url) },
                            home: world.root.appendingPathComponent("home", isDirectory: true), waitSeconds: 10)
        }

        // A bundle that is not Driftglass is refused before anything goes.
        if !includeLibrary {
            model.uninstallTarget = target(application: world.foreignBundle)
            window.showUninstall(nil)
            await settle()
            let view = model.uninstallView
            check("\(tag): a bundle with another identifier is refused before anything is removed",
                  !view.canRemove && view.stateIsError && view.state?.contains("com.example.other") == true
                    && window.uninstallSheet?.panel.removeButton.isEnabled == false && jobs.loaded() != nil
                    && FileManager.default.fileExists(atPath: world.paths.socket.path),
                  view.state ?? "no state")
            window.closeUninstall()
        }

        model.uninstallTarget = target(application: world.bundle)
        window.showUninstall(nil)
        await settle()
        guard let panel = window.uninstallSheet?.panel else {
            check("\(tag): the sheet", false, "not built")
            return
        }
        let survey = model.uninstall.survey
        let goes = panel.goesTexts.joined(separator: "\n")
        let stays = panel.staysTexts.joined(separator: "\n")
        let masked = { (url: URL) in LaunchFactsCollector.mask(url.path, identity: .current) }
        check("\(tag): the sheet lists what goes, measured",
              goes.contains(label) && goes.contains(masked(world.paths.jobDirectory)) && goes.contains(masked(jobs.loginFile))
                && goes.contains(masked(support)) && goes.contains(masked(world.bundle)) && goes.contains("Корзину")
                && goes.contains(Text.uninstallCategoryName(.audio)) && goes.contains(Text.uninstallCategoryName(.socketsAndLocks))
                && goes.contains("hosts") && goes.contains(Text.uninstallCategoryName(.sceneHosts)) && !goes.contains(Self.foreignName)
                && (survey?.bytes(.audio) ?? 0) >= 8192 && (survey?.bytes(.caches) ?? 0) >= 6144
                && survey?.jobLoaded == true && survey?.loginCopy != nil && panel.removeButton.isEnabled,
              goes.replacingOccurrences(of: "\n", with: " | "))
        check("\(tag): the library has its own switch, off when the sheet opens",
              !panel.libraryCheckbox.isHidden && panel.libraryCheckbox.state == .off && !model.uninstall.includeLibrary
                && panel.libraryCheckbox.title.contains(Text.bytes(survey?.bytes(.library) ?? -1)) && (survey?.bytes(.library) ?? 0) >= 16384,
              panel.libraryCheckbox.title)
        check("\(tag): the sheet says what stays",
              stays.contains(Text.uninstallStaysSteam) && stays.contains(Text.uninstallStaysPermission) && stays.contains(Text.uninstallStaysShortcut)
                && stays.contains(masked(world.paths.libraryRoot)) && stays.contains(Self.foreignName) == !includeLibrary,
              stays.replacingOccurrences(of: "\n", with: " | "))
        let height = window.uninstallSheet.map { $0.window.contentRect(forFrameRect: $0.window.frame).height } ?? 0
        let buttonFrame = panel.removeButton.convert(panel.removeButton.bounds, to: panel)
        check("\(tag): the sheet is no taller than the screen allows and its buttons lie inside it",
              height > 0 && height <= UninstallPanel.maximumHeight + 0.5 && panel.bounds.contains(buttonFrame),
              "height \(height) of at most \(UninstallPanel.maximumHeight), «Удалить…» at \(buttonFrame), lists scroll: \(panel.scrolls)")
        picture("\(name)-sheet")
        if includeLibrary {
            panel.libraryCheckbox.state = .on
            panel.libraryToggled(nil)
            await settle()
            let goes = panel.goesTexts.joined(separator: "\n")
            check("\(tag): with the switch on the library is among what goes, not what stays",
                  model.uninstall.includeLibrary && goes.contains(masked(world.paths.libraryRoot))
                    && !panel.staysTexts.joined().contains(masked(world.paths.libraryRoot)) && panel.isLibraryNoteHidden,
                  goes.replacingOccurrences(of: "\n", with: " | "))
            picture("\(name)-library-on")
        }

        // Two steps: «Удалить…», then the question. Declined first: nothing happens.
        var questions: [Confirmation] = []
        var answer = false
        window.confirm = { question, decide in
            questions.append(question)
            decide(answer)
        }
        var quits: [String] = []
        delegate.terminationInterceptor = { source in
            quits.append(source)
            return false
        }
        panel.removeButton.performClick(nil)
        await settle()
        let question = questions.last
        check("\(tag): «Удалить…» asks first, naming what will be deleted",
              questions.count == 1 && question?.title == Text.confirmUninstallTitle && question?.button == Text.confirmUninstallButton
                && question?.text.contains(label) == true && question?.text.contains(Text.uninstallPartLoginCopy) == true
                && question?.text.contains(masked(world.bundle)) == true
                && (question?.text.contains(Text.uninstallPartLibrary(Text.bytes(survey?.bytes(.library) ?? -1))) == true) == includeLibrary,
              question?.text ?? "no question")
        check("\(tag): a declined question removes nothing",
              jobs.loaded() != nil && FileManager.default.fileExists(atPath: jobs.loginFile.path) && FileManager.default.fileExists(atPath: world.bundle.path)
                && model.uninstall.report == nil && remover.commands.isEmpty && trashed.moved.isEmpty && quits.isEmpty,
              "job loaded: \(jobs.loaded() != nil)")
        answer = true
        panel.removeButton.performClick(nil)
        await settle()
        let report = model.uninstall.report
        check("\(tag): the removal is complete", report?.completed == true && report?.failure == nil,
              report.map { done in ((done.failure.map { [$0] } ?? []) + done.lines).joined(separator: " ") } ?? "no report")

        // The job and its files, through the job manager.
        let commands = launchd.commands
        check("\(tag): the job is unloaded and its files removed through the job manager",
              jobs.loaded() == nil && report?.unloaded == true && commands.contains(["bootout", jobs.target])
                && !FileManager.default.fileExists(atPath: jobs.loginFile.path) && !FileManager.default.fileExists(atPath: jobs.descriptionFile.path)
                && Set(report?.jobFilesRemoved.map(\.path) ?? []).isSuperset(of: [jobs.loginFile.path, jobs.descriptionFile.path])
                && (try? Data(contentsOf: world.otherLoginFile)) == otherLoginBefore && otherLoginBefore != nil,
              "launchctl: \(commands.map { $0.joined(separator: " ") }.joined(separator: "; "))")
        check("\(tag): launchctl was asked about the world's label only",
              commands.allSatisfy { $0.count < 2 || $0[1] == jobs.domain || $0[1] == jobs.target }
                && !commands.contains { $0.contains { $0.hasSuffix("/" + JobLabel.real) || $0 == JobLabel.real } }
                && commands.filter { $0.first == "bootstrap" }.allSatisfy { $0.last?.hasPrefix(world.root.path + "/") == true },
              "\(commands.count) commands")
        if real, let agentPid {
            check("\(tag): the world's agent ended", kill(agentPid, 0) != 0 && errno == ESRCH, "pid \(agentPid)")
        }
        check("\(tag): the agent's remover of web storage was asked for this folder",
              remover.commands == [[program, "--remove-web-data", "--runtime-dir", support.path]],
              remover.commands.map { $0.joined(separator: " ") }.joined(separator: "; "))

        // The folder: everything but the library, or all of it.
        let left = (try? FileManager.default.contentsOfDirectory(atPath: support.path))?.sorted() ?? []
        let inside = report?.removedPaths.allSatisfy { $0.hasPrefix(support.path + "/") } ?? false
        if includeLibrary {
            check("\(tag): the support folder is gone, library and all", !FileManager.default.fileExists(atPath: support.path)
                    && report?.supportFolderRemoved == true && inside,
                  "\(report?.removedPaths.count ?? 0) paths removed, every one inside \(support.path): \(inside)")
        } else {
            check("\(tag): only the library and the file that is not Driftglass's are left, as they were",
                  left == [world.paths.libraryRoot.lastPathComponent, Self.foreignName].sorted()
                    && SelfTestWorld.fingerprint(world.paths.libraryRoot) == libraryBefore && !libraryBefore.isEmpty && inside
                    && foreignBefore != nil && (try? Data(contentsOf: foreignFile)) == foreignBefore && report?.foreignKept == [Self.foreignName],
                  "left: \(left); \(report?.removedPaths.count ?? 0) paths removed, every one inside the folder: \(inside)")
        }
        let outsideAfter = [world.neighbour, world.template, world.foreignBundle].map(SelfTestWorld.fingerprint)
        check("\(tag): nothing outside the support folder was touched; the links that pointed out were removed themselves",
              outsideAfter == outsideBefore && !outsideBefore[0].isEmpty
                && report?.removedPaths.contains(world.paths.cacheDirectory.appendingPathComponent("escape").path) == true
                && report?.removedPaths.contains(world.paths.storageDirectory.appendingPathComponent("link-out").path) == true,
              "the neighbour folder, the test bundle's template and a foreign bundle compared by name, size and time")

        // The application: into the (stand-in) Trash, then the application is asked to quit.
        check("\(tag): the copy of the test bundle went to the Trash and nothing else did",
              trashed.moved == [world.bundle] && !FileManager.default.fileExists(atPath: world.bundle.path)
                && FileManager.default.fileExists(atPath: world.trash.appendingPathComponent("Driftglass.app/Contents/Info.plist").path)
                && report?.trashedApplication?.path == world.trash.appendingPathComponent("Driftglass.app").path,
              trashed.moved.map(\.path).joined(separator: ", "))
        check("\(tag): the application quits at the end", quits.count == 1, quits.joined(separator: "; "))
        picture("\(name)-done")
        window.closeUninstall()
        model.uninstallTarget = nil
    }
}

/// Records every command and hands it to another runner.
final class RecordingRunner: CommandRunning, @unchecked Sendable {
    private let inner: any CommandRunning
    private let lock = NSLock()
    private var log: [[String]] = []

    init(inner: any CommandRunning) {
        self.inner = inner
    }

    var commands: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        lock.lock()
        log.append(arguments)
        lock.unlock()
        return inner.run(executable, arguments)
    }
}

/// launchd in memory: `print`, `bootstrap`, `bootout` and `kickstart` as macOS 26.5.2 answers them.
final class StandInLaunchd: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var jobs: [String: (path: String, arguments: [String])] = [:]

    func isLoaded(_ target: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return jobs[target] != nil
    }

    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        lock.lock()
        defer { lock.unlock() }
        guard executable == AgentJobManager.launchctl, let verb = arguments.first, arguments.count >= 2 else { return CommandResult(status: 64, output: "usage") }
        switch verb {
        case "print":
            guard let job = jobs[arguments[1]] else { return CommandResult(status: 113, output: "Could not find service") }
            let lines = ["\(arguments[1]) = {", "\tpath = \(job.path)", "\tstate = running", "\tprogram = \(job.arguments.first ?? "")", "\targuments = {"]
                + job.arguments.map { "\t\t\($0)" } + ["\t}", "\tpid = 4242", "}"]
            return CommandResult(status: 0, output: lines.joined(separator: "\n"))
        case "bootstrap":
            guard arguments.count >= 3, let data = FileManager.default.contents(atPath: arguments[2]),
                  let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let label = plist["Label"] as? String, let program = plist["ProgramArguments"] as? [String] else {
                return CommandResult(status: 5, output: "Bootstrap failed: 5: Input/output error")
            }
            let target = arguments[1] + "/" + label
            guard jobs[target] == nil else { return CommandResult(status: 5, output: "Bootstrap failed: 5: Input/output error") }
            jobs[target] = (arguments[2], program)
            return CommandResult(status: 0, output: "")
        case "bootout":
            guard jobs.removeValue(forKey: arguments[1]) != nil else { return CommandResult(status: 3, output: "Boot-out failed: 3: No such process") }
            return CommandResult(status: 0, output: "")
        case "kickstart":
            return CommandResult(status: jobs[arguments[1]] == nil ? 113 : 0, output: "")
        default:
            return CommandResult(status: 64, output: "unknown")
        }
    }
}

/// An agent that answers `status` while the stand-in launchd has its job, as a launchd job's agent does.
struct StandInAgent: AgentTransport {
    let launchd: StandInLaunchd
    let target: String

    func send(_ request: AgentRequest, timeout: TimeInterval) throws -> AgentReply {
        guard launchd.isLoaded(target) else { throw AgentClientError.notRunning(socketPath: "stand-in") }
        return AgentReply(ok: true, error: nil, state: AgentSnapshot(version: 2, pid: 4242, capabilities: ["restart-safe"]))
    }
}

/// The agent's remover of web storage, recorded and answered as `driftglass-agent --remove-web-data` answers
/// when the index lists nothing. Nothing is run.
final class StandInRemover: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [[String]] = []

    var commands: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        lock.lock()
        log.append([executable] + arguments)
        lock.unlock()
        return CommandResult(status: 0, output: "0 of 0 web data store(s) removed")
    }
}

/// The Trash of a world: the bundle is moved into a folder of the world.
final class TrashRecorder: @unchecked Sendable {
    let trash: URL
    private let lock = NSLock()
    private var log: [URL] = []

    init(trash: URL) {
        self.trash = trash
    }

    var moved: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    func move(_ url: URL) async throws -> URL? {
        let destination = trash.appendingPathComponent(url.lastPathComponent, isDirectory: true)
        try FileManager.default.moveItem(at: url, to: destination)
        record(url)
        return destination
    }

    private func record(_ url: URL) {
        lock.lock()
        log.append(url)
        lock.unlock()
    }
}
