import Darwin
import Foundation
import Testing
@testable import DriftglassCore

// Increment 8: «Удалить Driftglass…». Every test works in a throw-away sandbox under $TMPDIR with a
// launchd in memory (FakeLaunchd), a Trash folder of its own and a recorded web-storage remover:
// no real launchd job, no real Trash, never the application's own folder or label.

/// An agent that answers while the fake launchd has its job (or, `byHand`, without one).
final class JobBoundAgent: AgentTransport, @unchecked Sendable {
    let launchd: FakeLaunchd
    let target: String
    private let lock = NSLock()
    private var names: [String] = []
    private var startedByHand = false
    /// A `quit` request ends an agent started by hand.
    var quitsOnRequest = true
    var helperPid: Int32?

    init(launchd: FakeLaunchd, target: String) {
        self.launchd = launchd
        self.target = target
    }

    var byHand: Bool {
        get { lock.lock(); defer { lock.unlock() }; return startedByHand }
        set { lock.lock(); startedByHand = newValue; lock.unlock() }
    }

    var requests: [String] { lock.lock(); defer { lock.unlock() }; return names }

    func send(_ request: AgentRequest, timeout: TimeInterval) throws -> AgentReply {
        lock.lock()
        defer { lock.unlock() }
        names.append(request.name)
        guard launchd.job(target) != nil || startedByHand else { throw AgentClientError.notRunning(socketPath: "/fake") }
        if request.name == "quit", quitsOnRequest { startedByHand = false }
        var state = AgentSnapshot(version: 2, pid: 77)
        if let helperPid { state.audio = AudioStatus(helper: "running", helperPid: helperPid) }
        return AgentReply(ok: true, error: nil, state: state)
    }
}

/// The agent's remover of web storage, recorded; it also notes what the world looked like when it ran.
final class RecordedRemover: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [[String]] = []
    var status: Int32 = 0
    /// Called when it runs (to look at the world at that moment).
    var onRun: (@Sendable () -> Void)?

    var commands: [[String]] { lock.lock(); defer { lock.unlock() }; return log }

    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        lock.lock()
        log.append([executable] + arguments)
        let status = self.status
        lock.unlock()
        onRun?()
        return CommandResult(status: status, output: status == 0 ? "0 of 0 web data store(s) removed" : "driftglass-agent: the web storage of 100 was not removed: busy")
    }
}

/// A Trash folder of the sandbox.
final class TrashBox: @unchecked Sendable {
    let folder: URL
    private let lock = NSLock()
    private var log: [URL] = []
    var fails = false
    var onMove: (@Sendable () -> Void)?

    init(folder: URL) {
        self.folder = folder
    }

    var moved: [URL] { lock.lock(); defer { lock.unlock() }; return log }

    private func note(_ url: URL) {
        lock.lock()
        log.append(url)
        lock.unlock()
    }

    func move(_ url: URL) async throws -> URL? {
        onMove?()
        if fails { throw UninstallFailure("the Trash refused") }
        let destination = folder.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: destination)
        note(url)
        return destination
    }
}

/// A support folder with every kind of file, a "start at login" folder, a job loaded in the fake
/// launchd, a bundle, a neighbour folder outside, and symbolic links that point out of the folder.
struct UninstallWorld {
    let sandbox: Sandbox
    let paths: AppPaths
    let launchd = FakeLaunchd()
    let manager: AgentJobManager
    let agent: JobBoundAgent
    let remover = RecordedRemover()
    let trash: TrashBox
    let bundle: URL
    let neighbour: URL
    let otherLoginFile: URL
    let program: URL
    let label = "local.driftglass.agent.dev-uninstall-test"

    init(loadJob: Bool = true, loginCopy: Bool = true, program existing: Bool = true) throws {
        sandbox = try Sandbox()
        let support = sandbox.root.appendingPathComponent("Driftglass", isDirectory: true)
        paths = AppPaths(supportDirectory: support, isOverridden: true,
                         loginAgentsDirectory: sandbox.root.appendingPathComponent("LaunchAgents", isDirectory: true))
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        program = sandbox.root.appendingPathComponent("Driftglass.app/Contents/Helpers/driftglass-agent")
        bundle = sandbox.root.appendingPathComponent("Driftglass.app", isDirectory: true)
        try sandbox.file("Driftglass.app/Contents/Info.plist", Self.infoPlist("local.driftglass.app"))
        if existing {
            try sandbox.file("Driftglass.app/Contents/Helpers/driftglass-agent", "#!/bin/sh\nexit 0\n")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        }
        manager = AgentJobManager(job: AgentJobDescription.make(paths: paths, agentPath: program.path, label: label),
                                  descriptionFile: paths.jobDescription(label: label), loginFile: paths.loginJobDescription(label: label),
                                  domain: "gui/502", runner: launchd, pollInterval: 0.01)
        agent = JobBoundAgent(launchd: launchd, target: manager.target)
        trash = TrashBox(folder: try sandbox.folder("Trash"))
        neighbour = try sandbox.folder("neighbour")
        try sandbox.file("neighbour/keep.txt", "outside\n")
        try sandbox.file("neighbour/inner/also.txt", "outside too\n")
        otherLoginFile = try sandbox.file("LaunchAgents/com.example.other.plist", "not ours\n")
        if loadJob {
            if existing {
                _ = try manager.ensureRunning()
            } else {
                // The job of an agent whose program has gone.
                try FileManager.default.createDirectory(at: paths.jobDirectory, withIntermediateDirectories: true)
                try manager.job.data().write(to: manager.descriptionFile)
                launchd.load(target: manager.target, path: manager.descriptionFile.path, arguments: [program.path])
            }
        }
        if loginCopy { try manager.setLoginItem(true) }
        // What the agent and the application keep in the folder.
        for file in [paths.socket, paths.agentLock, paths.instanceLock, paths.agentLog, paths.launchLog, paths.agentJobLog, paths.agentState, paths.agentRuns] {
            try Data("x\n".utf8).write(to: file)
        }
        try Data("rotated\n".utf8).write(to: URL(fileURLWithPath: paths.launchLog.path + ".1"))
        try sandbox.file("Driftglass/.agent-state.json.99.tmp", "{}")
        try sandbox.file("Driftglass/cache/remux/clip.mp4", String(repeating: "m", count: 4000))
        try sandbox.file("Driftglass/cache/web/stores.json", #"{"version":1,"stores":{}}"#)
        try sandbox.file("Driftglass/storage/scene/k/s.json", "{}")
        try sandbox.file("Driftglass/audio/pcm.ring", String(repeating: "r", count: 3000))
        try sandbox.file("Driftglass/hosts/README", "read only\n")
        try sandbox.file("Driftglass/library/library.sqlite", String(repeating: "l", count: 5000))
        try sandbox.file("Driftglass/library/items/100/project.json", "{}")
        try FileManager.default.createSymbolicLink(at: paths.cacheDirectory.appendingPathComponent("escape"), withDestinationURL: neighbour)
        try FileManager.default.createSymbolicLink(at: support.appendingPathComponent("link-out"), withDestinationURL: neighbour.appendingPathComponent("keep.txt"))
    }

    static func infoPlist(_ identifier: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>CFBundleIdentifier</key><string>\(identifier)</string></dict></plist>
        """
    }

    func target(application: URL? = nil, home: URL? = nil, waitSeconds: Double = 2) -> UninstallTarget {
        let trash = self.trash
        return UninstallTarget(paths: paths, jobs: manager, transport: agent, application: application ?? bundle,
                               applicationIdentifier: "local.driftglass.app", runner: remover, trash: { try await trash.move($0) },
                               home: home ?? sandbox.root.appendingPathComponent("home"), waitSeconds: waitSeconds)
    }

    func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: paths.supportDirectory.path)) ?? []).sorted() }

    /// Names, sizes and times of everything below a folder (links not followed).
    static func fingerprint(_ folder: URL) -> [String] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return [] }
        var lines: [String] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            lines.append("\(url.path) \(values?.fileSize ?? -1) \(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)")
        }
        return lines.sorted()
    }
}

@Suite struct SupportFolderTests {
    @Test func nestedEntriesGoAndLinksAreRemovedWithoutBeingFollowed() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let outside = try sandbox.file("outside/keep.txt", "keep\n")
        try sandbox.file("support/a/b/c.txt", "c")
        try sandbox.file("support/stay.txt", "s")
        let support = sandbox.root.appendingPathComponent("support")
        try FileManager.default.createSymbolicLink(at: support.appendingPathComponent("a/link-dir"), withDestinationURL: outside.deletingLastPathComponent())
        try FileManager.default.createSymbolicLink(at: support.appendingPathComponent("link-file"), withDestinationURL: outside)
        let before = UninstallWorld.fingerprint(outside.deletingLastPathComponent())

        let removal = SupportFolder.remove(names: ["a", "link-file", "missing"], from: support)
        #expect(removal.failed.isEmpty)
        #expect(Set(removal.removed) == Set(["a/b/c.txt", "a/b", "a/link-dir", "a", "link-file"].map { support.path + "/" + $0 }))
        #expect(try FileManager.default.contentsOfDirectory(atPath: support.path) == ["stay.txt"])
        #expect(UninstallWorld.fingerprint(outside.deletingLastPathComponent()) == before)
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func aNameThatIsNotOneComponentIsRefused() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        try sandbox.file("support/a/x", "x")
        try sandbox.file("sibling/y", "y")
        let support = sandbox.root.appendingPathComponent("support")
        let removal = SupportFolder.remove(names: ["..", "../sibling", "a/x", "", "."], from: support)
        #expect(removal.removed.isEmpty)
        #expect(removal.failed.count == 5)
        #expect(FileManager.default.fileExists(atPath: sandbox.root.appendingPathComponent("sibling/y").path))
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent("a/x").path))
    }

    @Test func aSupportFolderThatIsALinkIsNotEntered() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let real = try sandbox.folder("real")
        try sandbox.file("real/keep.txt", "k")
        let link = sandbox.root.appendingPathComponent("support")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let removal = SupportFolder.remove(names: ["keep.txt"], from: link)
        #expect(removal.removed.isEmpty)
        #expect(removal.failed["keep.txt"] != nil)
        #expect(FileManager.default.fileExists(atPath: real.appendingPathComponent("keep.txt").path))
    }
}

@Suite struct UninstallGuardTests {
    @Test func onlyAFolderDeepEnoughAndNotAboveHomeMayBeEmptied() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        #expect(UninstallGuard.problem(support: URL(fileURLWithPath: "/"), home: home) != nil)
        #expect(UninstallGuard.problem(support: URL(fileURLWithPath: "/Users"), home: home) != nil)
        #expect(UninstallGuard.problem(support: home, home: home) != nil)
        #expect(UninstallGuard.problem(support: URL(fileURLWithPath: "/Users/someone/../someone"), home: home) != nil)
        #expect(UninstallGuard.problem(support: URL(fileURLWithPath: "/tmp/x"), home: home) != nil)
        #expect(UninstallGuard.problem(support: URL(fileURLWithPath: "/Users/someone/Library/Application Support/Driftglass"), home: home) == nil)
    }

    @Test func childrenAreOneComponentDirectlyInside() {
        let support = URL(fileURLWithPath: "/Users/someone/Library/Application Support/Driftglass", isDirectory: true)
        #expect(UninstallGuard.childName(support.appendingPathComponent("library"), of: support) == "library")
        #expect(UninstallGuard.childName(support.appendingPathComponent("cache/web"), of: support) == nil)
        #expect(UninstallGuard.childName(support.appendingPathComponent("../Other"), of: support) == nil)
        #expect(UninstallGuard.childName(URL(fileURLWithPath: "/Users/someone/Library/LaunchAgents/x.plist"), of: support) == nil)
    }

    @Test func theApplicationsOwnPathsAreAllDirectlyInsideItsFolder() throws {
        let paths = AppPaths(supportDirectory: URL(fileURLWithPath: "/Users/someone/Library/Application Support/Driftglass", isDirectory: true),
                             isOverridden: false, loginAgentsDirectory: URL(fileURLWithPath: "/Users/someone/Library/LaunchAgents", isDirectory: true))
        let known = try UninstallGuard.knownNames(paths).get()
        #expect(known[.library] == ["library"])
        #expect(known[.jobFiles] == ["launchd"])
        // 1.1.1: the keeper's one-keeper lock, its logs and its settings are the application's too.
        #expect(known[.socketsAndLocks] == ["agent.sock", "agent.lock", "app.lock", "steamrow-watch.lock"])
        #expect(UninstallGuard.category(of: "steamrow.log", known: known) == .logs)
        #expect(UninstallGuard.category(of: "steamrow.log.1", known: known) == .logs)
        #expect(UninstallGuard.category(of: "steamrow-launchd.log", known: known) == .logs)
        #expect(UninstallGuard.category(of: "steamrow-settings.json", known: known) == .state)
        #expect(UninstallGuard.category(of: "agent.log.1", known: known) == .logs)
        #expect(UninstallGuard.category(of: "launch.log.1", known: known) == .logs)
        #expect(UninstallGuard.category(of: ".agent-state.json.123.tmp", known: known) == .state)
        #expect(UninstallGuard.category(of: "cache", known: known) == .caches)
        #expect(UninstallGuard.category(of: "storage", known: known) == .sceneStorage)
        #expect(UninstallGuard.category(of: "audio", known: known) == .audio)
        #expect(UninstallGuard.category(of: "hosts", known: known) == .sceneHosts)
        #expect(UninstallGuard.category(of: "thesis.docx", known: known) == .foreign)
        #expect(UninstallGuard.category(of: "Photos", known: known) == .foreign)
        #expect(UninstallGuard.category(of: "library", known: known) == .library)
    }

    @Test func onlyABundleWithTheApplicationsIdentifierGoesToTheTrash() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        try sandbox.file("A.app/Contents/Info.plist", UninstallWorld.infoPlist("local.driftglass.app"))
        try sandbox.file("B.app/Contents/Info.plist", UninstallWorld.infoPlist("com.example.other"))
        try sandbox.file("C/Contents/Info.plist", UninstallWorld.infoPlist("local.driftglass.app"))
        try FileManager.default.createSymbolicLink(at: sandbox.root.appendingPathComponent("D.app"), withDestinationURL: sandbox.root.appendingPathComponent("A.app"))
        #expect(UninstallGuard.applicationProblem(sandbox.root.appendingPathComponent("A.app"), identifier: "local.driftglass.app") == nil)
        #expect(UninstallGuard.applicationProblem(sandbox.root.appendingPathComponent("B.app"), identifier: "local.driftglass.app")?.contains("com.example.other") == true)
        #expect(UninstallGuard.applicationProblem(sandbox.root.appendingPathComponent("C"), identifier: "local.driftglass.app") != nil)
        #expect(UninstallGuard.applicationProblem(sandbox.root.appendingPathComponent("D.app"), identifier: "local.driftglass.app") != nil)
        #expect(UninstallGuard.applicationProblem(sandbox.root.appendingPathComponent("E.app"), identifier: "local.driftglass.app") != nil)
    }
}

@Suite struct RemoveJobTests {
    @Test func theJobIsUnloadedItsFilesGoAndNothingIsLoadedAgain() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        _ = try fixture.manager.ensureRunning()
        _ = try fixture.manager.reconcileRestartRule(agentRestartSafe: true)
        try fixture.manager.setLoginItem(true)
        #expect(FileManager.default.fileExists(atPath: fixture.manager.factsFile.path))
        let other = try fixture.sandbox.file("LaunchAgents/com.example.other.plist", "not ours")
        let before = fixture.verbs.count

        let removal = try fixture.manager.removeJob()
        #expect(removal.unloaded)
        #expect(Array(fixture.verbs.dropFirst(before)) == ["bootout"])
        #expect(fixture.launchd.job(fixture.manager.target) == nil)
        #expect(Set(removal.removed) == [fixture.manager.loginFile, fixture.manager.descriptionFile, fixture.manager.factsFile])
        #expect(removal.removedFolder)
        #expect(!FileManager.default.fileExists(atPath: fixture.sandbox.paths.jobDirectory.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func aJobThatIsNotLoadedStillLosesItsFiles() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        try fixture.manager.setLoginItem(true)
        let removal = try fixture.manager.removeJob()
        #expect(!removal.unloaded)
        #expect(!fixture.verbs.contains("bootout"))
        #expect(removal.removed == [fixture.manager.loginFile])
    }

    @Test func aLinkInPlaceOfTheCopyIsRemovedItselfNotWhatItPointsAt() throws {
        let fixture = try JobFixture()
        defer { fixture.sandbox.remove() }
        let target = try fixture.sandbox.file("elsewhere/precious.plist", "keep")
        try FileManager.default.createDirectory(at: fixture.manager.loginFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fixture.manager.loginFile, withDestinationURL: target)
        let removal = try fixture.manager.removeJob()
        #expect(removal.removed == [fixture.manager.loginFile])
        #expect(try String(contentsOf: target, encoding: .utf8) == "keep")
    }
}

@Suite struct UninstallerTests {
    @Test func everythingButTheLibraryGoesInOrderAndNothingOutsideIsTouched() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let libraryBefore = UninstallWorld.fingerprint(world.paths.libraryRoot)
        let outsideBefore = UninstallWorld.fingerprint(world.neighbour)
        let launchd = world.launchd
        let target = world.manager.target
        let support = world.paths.supportDirectory
        // The order: the job is gone before the remover runs, and the folder is emptied before the
        // bundle goes to the Trash.
        let seenByRemover = Locked<(jobLoaded: Bool, socket: Bool)?>(nil)
        world.remover.onRun = { seenByRemover.set((launchd.job(target) != nil, FileManager.default.fileExists(atPath: support.appendingPathComponent("agent.sock").path))) }
        let seenByTrash = Locked<[String]?>(nil)
        world.trash.onMove = { seenByTrash.set(((try? FileManager.default.contentsOfDirectory(atPath: support.path)) ?? []).sorted()) }

        let report = await Uninstaller.perform(world.target(), includeLibrary: false)
        #expect(report.completed, "\(report.failure ?? "") \(report.lines)")
        #expect(report.unloaded)
        #expect(world.launchd.job(target) == nil)
        #expect(world.launchd.commands.filter { $0.first != "print" }.last == ["bootout", target])
        #expect(!FileManager.default.fileExists(atPath: world.manager.loginFile.path))
        #expect(FileManager.default.fileExists(atPath: world.otherLoginFile.path))
        #expect(world.remover.commands == [[world.program.path, "--remove-web-data", "--runtime-dir", support.path]])
        #expect(seenByRemover.value?.jobLoaded == false)
        #expect(seenByRemover.value?.socket == true)
        #expect(seenByTrash.value == ["library", "link-out"])
        // The top-level link is not Driftglass's: it stays, and what it points at is untouched.
        #expect(world.names() == ["library", "link-out"])
        #expect(report.keptNames == ["library", "link-out"])
        #expect(report.foreignKept == ["link-out"])
        #expect(!report.supportFolderRemoved)
        #expect(UninstallWorld.fingerprint(world.paths.libraryRoot) == libraryBefore)
        #expect(UninstallWorld.fingerprint(world.neighbour) == outsideBefore)
        #expect(report.removedPaths.allSatisfy { $0.hasPrefix(support.path + "/") })
        #expect(!report.removedPaths.contains(support.appendingPathComponent("link-out").path))
        #expect(report.removedPaths.contains(world.paths.cacheDirectory.appendingPathComponent("escape").path))
        #expect(world.trash.moved == [world.bundle])
        #expect(report.trashedApplication?.path == world.trash.folder.appendingPathComponent("Driftglass.app").path)
        #expect(!FileManager.default.fileExists(atPath: world.bundle.path))
    }

    @Test func withTheSwitchTheLibraryAndTheFolderGoToo() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        // Only Driftglass's own entries: the folder can go.
        try FileManager.default.removeItem(at: world.paths.supportDirectory.appendingPathComponent("link-out"))
        let report = await Uninstaller.perform(world.target(), includeLibrary: true)
        #expect(report.completed, "\(report.failure ?? "")")
        #expect(report.supportFolderRemoved)
        #expect(!FileManager.default.fileExists(atPath: world.paths.supportDirectory.path))
        #expect(FileManager.default.fileExists(atPath: world.neighbour.appendingPathComponent("keep.txt").path))
        #expect(report.lines.contains(Text.uninstallFolderRemoved))
    }

    @Test func aForeignBundleIsRefusedBeforeAnythingHappens() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        try world.sandbox.file("Other.app/Contents/Info.plist", UninstallWorld.infoPlist("com.example.other"))
        let before = world.names()
        let report = await Uninstaller.perform(world.target(application: world.sandbox.root.appendingPathComponent("Other.app")), includeLibrary: true)
        #expect(!report.completed)
        #expect(report.failure?.contains("com.example.other") == true)
        #expect(world.launchd.job(world.manager.target) != nil)
        #expect(world.names() == before)
        #expect(world.remover.commands.isEmpty)
        #expect(world.trash.moved.isEmpty)
    }

    @Test func theHomeFolderIsNeverEmptied() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let report = await Uninstaller.perform(world.target(home: world.paths.supportDirectory), includeLibrary: true)
        #expect(report.failure == Text.uninstallUnsafeFolder(world.paths.supportDirectory.path))
        #expect(world.launchd.job(world.manager.target) != nil)
        #expect(world.names().contains("agent.sock"))
    }

    @Test func aFailingWebStorageRemoverStopsBeforeTheFiles() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        world.remover.status = 1
        let report = await Uninstaller.perform(world.target(), includeLibrary: false)
        #expect(!report.completed)
        #expect(report.failure?.hasPrefix("Агент не смог удалить хранилище веб-обоев (код 1)") == true)
        #expect(report.unloaded)
        #expect(world.names().contains("agent.sock") && world.names().contains("cache"))
        #expect(world.trash.moved.isEmpty)
        #expect(FileManager.default.fileExists(atPath: world.bundle.path))
    }

    @Test func storesWithoutAnAgentProgramStopBeforeTheFiles() async throws {
        let world = try UninstallWorld(loginCopy: false, program: false)
        defer { world.sandbox.remove() }
        try Data(#"{"version":1,"stores":{"100":"5D1C0F55-1A61-4C59-9AF6-3E0B0B7D1F00","200":"7D1C0F55-1A61-4C59-9AF6-3E0B0B7D1F00"}}"#.utf8)
            .write(to: world.paths.webStoreIndex)
        #expect(UninstallSurvey.webStoreCount(world.paths) == 2)
        let report = await Uninstaller.perform(world.target(), includeLibrary: false)
        #expect(report.failure?.contains("хранилищ веб-обоев 2") == true)
        #expect(world.remover.commands.isEmpty)
        #expect(world.names().contains("cache"))
    }

    @Test func withoutStoresAndWithoutAnAgentProgramTheRestStillGoes() async throws {
        let world = try UninstallWorld(loginCopy: false, program: false)
        defer { world.sandbox.remove() }
        let report = await Uninstaller.perform(world.target(), includeLibrary: false)
        #expect(report.completed, "\(report.failure ?? "")")
        #expect(report.lines.contains(Text.uninstallWebStorageNoProgram))
        #expect(world.remover.commands.isEmpty)
    }

    @Test func anAgentStartedByHandIsAskedToQuit() async throws {
        let world = try UninstallWorld(loadJob: false)
        defer { world.sandbox.remove() }
        world.agent.byHand = true
        let report = await Uninstaller.perform(world.target(), includeLibrary: false)
        #expect(report.completed, "\(report.failure ?? "")")
        #expect(!report.unloaded)
        #expect(world.agent.requests.contains("quit"))
        #expect(report.lines.contains(Text.uninstallAgentQuit))
    }

    @Test func anAgentThatWillNotQuitStopsEverythingAfterTheJob() async throws {
        let world = try UninstallWorld(loadJob: false)
        defer { world.sandbox.remove() }
        world.agent.byHand = true
        world.agent.quitsOnRequest = false
        let report = await Uninstaller.perform(world.target(waitSeconds: 0.4), includeLibrary: false)
        #expect(report.failure == Text.uninstallAgentStillAnswers)
        #expect(world.names().contains("agent.sock"))
        #expect(world.remover.commands.isEmpty)
        #expect(world.trash.moved.isEmpty)
    }

    @Test func theAudioHelperIsWaitedFor() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        helper.arguments = ["0.6"]
        try helper.run()
        world.agent.helperPid = helper.processIdentifier
        let started = Date()
        let report = await Uninstaller.perform(world.target(waitSeconds: 5), includeLibrary: false)
        helper.waitUntilExit()
        #expect(report.completed, "\(report.failure ?? "")")
        #expect(Date().timeIntervalSince(started) >= 0.4)
        #expect(!report.lines.contains { $0.contains("Помощник звука") })
    }

    @Test func aTrashThatRefusesLeavesTheApplicationAndSaysSo() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        world.trash.fails = true
        let report = await Uninstaller.perform(world.target(), includeLibrary: false)
        #expect(!report.completed)
        #expect(report.failure == Text.uninstallTrashFailed("the Trash refused"))
        #expect(FileManager.default.fileExists(atPath: world.bundle.path))
        #expect(world.names() == ["library", "link-out"])
    }

    @Test func outsideABundleNothingGoesToTheTrash() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        var target = world.target()
        target.application = nil
        let report = await Uninstaller.perform(target, includeLibrary: false)
        #expect(report.completed)
        #expect(report.lines.last == Text.uninstallNoBundle)
        #expect(world.trash.moved.isEmpty)
    }
}

@Suite struct UninstallSurveyTests {
    @Test func theSurveyMeasuresWhatGoesAndWhatStays() throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let survey = UninstallSurvey.make(world.target())
        #expect(survey.problem == nil)
        #expect(survey.supportExists && survey.jobLoaded)
        #expect(survey.loginCopy == world.manager.loginFile && survey.loginCopyBytes > 0)
        #expect(survey.bytes(.library) == 5002)
        #expect(survey.bytes(.audio) == 3000)
        #expect(survey.bytes(.caches) == 4000 + 25)
        #expect(survey.entries(.logs).map(\.name) == ["agent-launchd.log", "agent.log", "launch.log", "launch.log.1"])
        #expect(survey.entries(.sceneHosts).map(\.name) == ["hosts"])
        #expect(survey.foreignEntries.map(\.name) == ["link-out"])
        #expect(survey.foreignEntries.first?.isSymbolicLink == true)
        #expect(!survey.namesToRemove(includeLibrary: true).contains("link-out"))
        #expect(!survey.folderGoes(includeLibrary: true))
        #expect(survey.application == world.bundle && survey.applicationBytes > 0)
        #expect(survey.namesToRemove(includeLibrary: false).contains("library") == false)
        #expect(survey.namesToRemove(includeLibrary: true).contains("library"))
        let parts = survey.confirmationParts(includeLibrary: false)
        #expect(parts.first == Text.uninstallPartAgent(world.label))
        #expect(parts.contains(Text.uninstallPartLoginCopy))
        #expect(!parts.contains { $0.hasPrefix("библиотека") })
        #expect(survey.confirmationParts(includeLibrary: true).contains(Text.uninstallPartLibrary(Text.bytes(5002))))
    }

    @Test func aForeignBundleAndNoBundleAreSaidInTheSurvey() throws {
        let world = try UninstallWorld(loadJob: false, loginCopy: false)
        defer { world.sandbox.remove() }
        try world.sandbox.file("Other.app/Contents/Info.plist", UninstallWorld.infoPlist("com.example.other"))
        let foreign = UninstallSurvey.make(world.target(application: world.sandbox.root.appendingPathComponent("Other.app")))
        #expect(foreign.problem?.contains("com.example.other") == true && foreign.application == nil)
        var none = world.target()
        none.application = nil
        let survey = UninstallSurvey.make(none)
        #expect(survey.problem == nil && survey.applicationProblem == Text.uninstallNoBundle && survey.loginCopy == nil && !survey.jobLoaded)
    }

    @Test func theSheetListsTheLibraryAsStayingUntilItsSwitchIsOn() throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        var state = UninstallState()
        state.survey = UninstallSurvey.make(world.target())
        let off = UninstallView.make(state, available: true, fileWork: false)
        #expect(off.canRemove && off.librarySwitch == Text.uninstallLibrarySwitch(Text.bytes(5002)) && !off.includeLibrary)
        #expect(off.stays.first?.text.hasPrefix("Библиотека:") == true)
        #expect(!off.goes.contains { $0.text.hasPrefix("Библиотека:") })
        #expect(off.stays.map(\.text).suffix(3) == [Text.uninstallStaysSteam, Text.uninstallStaysPermission, Text.uninstallStaysShortcut])
        #expect(off.goes.last?.text.hasPrefix("Приложение") == true)
        state.includeLibrary = true
        let on = UninstallView.make(state, available: true, fileWork: false)
        #expect(on.goes.last?.text.hasPrefix("Библиотека:") == true && !on.stays.contains { $0.text.hasPrefix("Библиотека:") })
        let busy = UninstallView.make(state, available: true, fileWork: true)
        #expect(!busy.canRemove && busy.state == Text.uninstallBusyFiles)
        let unavailable = UninstallView.make(state, available: false, fileWork: false)
        #expect(!unavailable.canRemove && unavailable.state == Text.uninstallUnavailable)
        state.measuring = true
        #expect(UninstallView.make(state, available: true, fileWork: false).state == Text.uninstallMeasuring)
    }
}

@Suite @MainActor struct UninstallModelTests {
    /// A job of the model's own (sandbox) folder in a fake launchd, with or without its program.
    private func jobs(_ fixture: ModelFixture, program: Bool) throws -> (AgentJobManager, JobBoundAgent) {
        let launchd = FakeLaunchd()
        let agentPath = fixture.sandbox.root.appendingPathComponent("Driftglass.app/Contents/Helpers/driftglass-agent")
        if program {
            try fixture.sandbox.file("Driftglass.app/Contents/Helpers/driftglass-agent", "#!/bin/sh\nexit 0\n")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agentPath.path)
        }
        let label = "local.driftglass.agent.dev-model"
        let paths = fixture.sandbox.paths
        let manager = AgentJobManager(job: AgentJobDescription.make(paths: paths, agentPath: agentPath.path, label: label),
                                      descriptionFile: paths.jobDescription(label: label), loginFile: paths.loginJobDescription(label: label),
                                      domain: "gui/502", runner: launchd, pollInterval: 0.01)
        if program { _ = try manager.ensureRunning() }
        return (manager, JobBoundAgent(launchd: launchd, target: manager.target))
    }

    @Test func theModelRemovesItsOwnFolderFreezesAndAsksToQuit() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        try fixture.sandbox.file("agent.log", "x")
        let (manager, agent) = try jobs(fixture, program: true)
        let remover = RecordedRemover()
        fixture.model.uninstallTarget = UninstallTarget(paths: fixture.sandbox.paths, jobs: manager, transport: agent, application: nil,
                                                        applicationIdentifier: "local.driftglass.app", runner: remover,
                                                        trash: { _ in nil }, waitSeconds: 1)
        var finished: [UninstallReport] = []
        fixture.model.onUninstalled = { finished.append($0) }
        fixture.model.perform(.surveyUninstall)
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.uninstallView.canRemove)
        #expect(fixture.model.uninstallConfirmation?.text.contains(Text.uninstallPartAgent(manager.jobLabel)) == true)
        fixture.model.perform(.setUninstallLibrary(true))
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.uninstall.includeLibrary)
        fixture.model.perform(.uninstall)
        await fixture.model.waitUntilIdle()
        #expect(finished.count == 1 && finished.first?.completed == true, "\(fixture.model.message?.text ?? "")")
        #expect(finished.first?.unloaded == true && manager.loaded() == nil)
        #expect(remover.commands.count == 1)
        #expect(fixture.model.frozenForRemoval)
        // Driftglass's entries are gone; what the fixture keeps there that Driftglass never makes stays.
        let known = try UninstallGuard.knownNames(fixture.sandbox.paths).get()
        let left = try FileManager.default.contentsOfDirectory(atPath: fixture.sandbox.root.path).sorted()
        #expect(left.allSatisfy { UninstallGuard.category(of: $0, known: known) == .foreign }, "\(left)")
        #expect(!left.contains("library") && !left.contains("launchd") && !left.contains("agent.log"))
        #expect(finished.first?.foreignKept == left)
        // Nothing reaches the agent of the model or writes into the folder any more.
        let sent = fixture.agent.lines.count
        fixture.model.perform(.refresh)
        fixture.model.perform(.reloadLibrary)
        await fixture.model.poll(includeJob: true)
        await fixture.model.waitUntilIdle()
        #expect(fixture.agent.lines.count == sent)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.sandbox.root.path).sorted() == left)
    }

    @Test func aFailedRemovalUnfreezesAndSaysWhy() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        // No agent program, and a store listed: nothing could remove it, so nothing is removed.
        try fixture.sandbox.file("cache/web/stores.json", #"{"stores":{"100":"5D1C0F55-1A61-4C59-9AF6-3E0B0B7D1F00"}}"#)
        // An agent used this folder once (the moved folder needs a trace of it).
        try fixture.sandbox.file("agent.lock", "")
        let (manager, agent) = try jobs(fixture, program: false)
        fixture.model.uninstallTarget = UninstallTarget(paths: fixture.sandbox.paths, jobs: manager, transport: agent, application: nil,
                                                        applicationIdentifier: "local.driftglass.app", runner: RecordedRemover(),
                                                        trash: { _ in nil }, waitSeconds: 1)
        var finished = 0
        fixture.model.onUninstalled = { _ in finished += 1 }
        fixture.model.perform(.surveyUninstall)
        await fixture.model.waitUntilIdle()
        fixture.model.perform(.uninstall)
        await fixture.model.waitUntilIdle()
        #expect(finished == 0)
        #expect(!fixture.model.frozenForRemoval)
        #expect(fixture.model.message?.isError == true)
        #expect(fixture.model.message?.text.contains("хранилищ веб-обоев 1") == true, "\(fixture.model.message?.text ?? "")")
        #expect(fixture.model.uninstallView.stateIsError && fixture.model.uninstallView.canRemove)
        #expect(FileManager.default.fileExists(atPath: fixture.sandbox.paths.webStoreIndex.path))
        // The model works again.
        fixture.model.perform(.refresh)
        await fixture.model.waitUntilIdle()
        #expect(fixture.agent.lines.contains { $0.contains("\"status\"") })
    }

    @Test func withoutATargetNothingIsOffered() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        #expect(fixture.model.uninstallTarget == nil)
        #expect(!fixture.model.uninstallView.canRemove && fixture.model.uninstallView.state == Text.uninstallUnavailable)
        fixture.model.perform(.uninstall)
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.message?.text == Text.uninstallUnavailable)
        #expect(!fixture.jobs.calls.contains("removeJob"))
    }
}

/// A value several tasks write and a test reads.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        stored = value
    }

    var value: Value { lock.lock(); defer { lock.unlock() }; return stored }

    func set(_ value: Value) {
        lock.lock()
        stored = value
        lock.unlock()
    }
}
