import Darwin
import Foundation
import Testing
@testable import DriftglassCore

// Regression tests for the review of increment 8 («Удалить Driftglass…»). Every test works in a
// throw-away sandbox under $TMPDIR with the in-memory launchd (FakeLaunchd) of IncrementEightTests:
// no real launchd job, no real Trash, never the application's own folder or label.

/// A remover that answers with a fixed result (and can take its time).
final class AnsweringRemover: CommandRunning, @unchecked Sendable {
    let result: CommandResult
    let delay: TimeInterval
    private let lock = NSLock()
    private var count = 0

    init(_ result: CommandResult, delay: TimeInterval = 0) {
        self.result = result
        self.delay = delay
    }

    var runs: Int { lock.lock(); defer { lock.unlock() }; return count }

    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        lock.lock()
        count += 1
        lock.unlock()
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        return result
    }
}

/// Holds `flock` on a file, as a running agent holds `agent.lock`.
final class HeldLock {
    let descriptor: Int32

    init(_ url: URL, pid: Int32 = 4242) throws {
        descriptor = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0, flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw UninstallFailure("cannot hold \(url.path)") }
        ftruncate(descriptor, 0)
        let text = "\(pid)\n"
        _ = text.withCString { pwrite(descriptor, $0, strlen($0), 0) }
    }

    func release() {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}

private let oneStore = #"{"version":1,"stores":{"100":"5D1C0F55-1A61-4C59-9AF6-3E0B0B7D1F00"}}"#

@Suite struct UninstallReviewGuardTests {
    /// Finding 1: a folder three levels down, or one directly in the home folder or in ~/Library,
    /// was accepted.
    @Test func foldersOfTheHomeFolderAndOfLibraryAreNeverEmptied() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        for path in ["/Users/someone/Documents", "/Users/someone/Desktop", "/Users/someone/Library", "/Users/someone/Downloads",
                     "/Users/someone/Library/Application Support", "/Users/someone/Library/Caches", "/Users/someone/Movies",
                     "/a/b/c", "/Volumes/Disk/x"] {
            #expect(UninstallGuard.problem(support: URL(fileURLWithPath: path, isDirectory: true), home: home) != nil, "\(path)")
        }
        for path in ["/Users/someone/Library/Application Support/Driftglass", "/Users/someone/Documents/Driftglass", "/a/b/c/d",
                     "/Volumes/Disk/x/Driftglass"] {
            #expect(UninstallGuard.problem(support: URL(fileURLWithPath: path, isDirectory: true), home: home) == nil, "\(path)")
        }
        #expect(UninstallGuard.minimumLevels == 4)
    }

    @Test func theLockOfARunningAgentIsSeenAndAMissingOrFreeOneIsNot() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let lock = sandbox.root.appendingPathComponent("agent.lock")
        #expect(UninstallGuard.agentLockState(lock) == .free)
        #expect(!FileManager.default.fileExists(atPath: lock.path), "the probe never creates the file")
        try Data("1\n".utf8).write(to: lock)
        #expect(UninstallGuard.agentLockState(lock) == .free)
        let held = try HeldLock(lock, pid: 777)
        #expect(UninstallGuard.agentLockState(lock) == .held(pid: 777))
        held.release()
        #expect(UninstallGuard.agentLockState(lock) == .free)
    }

    @Test func theRemoversLastLineIsRead() {
        func read(_ text: String) -> [Int]? { Uninstaller.removerSummary(text).map { [$0.removed, $0.recorded] } }
        #expect(read("removed the web storage of 100\n1 of 1 web data store(s) removed") == [1, 1])
        #expect(read("0 of 0 web data store(s) removed") == [0, 0])
        #expect(read("1 of 2 web data store(s) removed") == [1, 2])
        #expect(Uninstaller.removerSummary("driftglass-agent: another agent is already running (pid 4242)") == nil)
        #expect(Uninstaller.removerSummary("") == nil)
        #expect(Uninstaller.removerSummary("x of y web data store(s) removed") == nil)
    }

    /// Finding 5: the volume check itself, on this Mac's sealed (read-only) system volume and on a
    /// writable one.
    @Test func aReadOnlyVolumeIsRecognised() {
        #expect(UninstallGuard.isOnReadOnlyVolume(URL(fileURLWithPath: "/System/Library", isDirectory: true)))
        #expect(!UninstallGuard.isOnReadOnlyVolume(URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)))
        #expect(UninstallGuard.locationProblem(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/Driftglass.app"), readOnly: false) != nil)
        #expect(UninstallGuard.locationProblem(URL(fileURLWithPath: "/Volumes/Driftglass 0.8.0/Driftglass.app"), readOnly: true) != nil)
        #expect(UninstallGuard.locationProblem(URL(fileURLWithPath: "/Applications/Driftglass.app"), readOnly: false) == nil)
    }

    /// Finding 2 (b): a command ended at the runner's time limit is said to be, even when it ends with 0 on SIGTERM.
    @Test func aCommandEndedAtTheTimeLimitIsMarked() {
        let started = Date()
        let result = SystemCommandRunner(timeout: 0.5).run("/bin/sh", ["-c", "trap 'exit 0' TERM; echo begun; while :; do sleep 0.1; done"])
        #expect(result.timedOut)
        #expect(result.status == 0)
        // The shell may add a line about its child that the signal ended.
        #expect(result.output.hasPrefix("begun"))
        #expect(Date().timeIntervalSince(started) < 5)
        let quick = SystemCommandRunner(timeout: 5).run("/bin/sh", ["-c", "echo done"])
        #expect(!quick.timedOut && quick.status == 0 && quick.output == "done")
    }
}

@Suite struct UninstallReviewRemovalTests {
    /// Finding 1: entries the application never makes are left where they are.
    @Test func entriesThatAreNotDriftglasssStayWithTheirFolder() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        try world.sandbox.file("Driftglass/thesis.docx", "precious")
        try world.sandbox.file("Driftglass/Photos/2026/a.jpg", "photo")
        let foreignBefore = UninstallWorld.fingerprint(world.paths.supportDirectory.appendingPathComponent("Photos"))
        let survey = UninstallSurvey.make(world.target())
        #expect(survey.foreignEntries.map(\.name) == ["Photos", "link-out", "thesis.docx"])
        #expect(!survey.namesToRemove(includeLibrary: true).contains("thesis.docx"))
        var state = UninstallState()
        state.survey = survey
        let view = UninstallView.make(state, available: true, fileWork: false)
        let stays = view.stays.first { $0.text == Text.uninstallForeignStays(LaunchFactsCollector.mask(world.paths.supportDirectory.path, identity: .current), 3) }
        #expect(stays?.detail?.contains("thesis.docx") == true)
        #expect(!view.goes.contains { ($0.detail ?? "").contains("thesis.docx") })

        let report = await Uninstaller.perform(world.target(), includeLibrary: true)
        #expect(report.completed, "\(report.failure ?? "")")
        #expect(world.names() == ["Photos", "link-out", "thesis.docx"])
        #expect(try String(contentsOf: world.paths.supportDirectory.appendingPathComponent("thesis.docx"), encoding: .utf8) == "precious")
        #expect(UninstallWorld.fingerprint(world.paths.supportDirectory.appendingPathComponent("Photos")) == foreignBefore)
        #expect(!report.supportFolderRemoved)
        #expect(report.foreignKept == ["Photos", "link-out", "thesis.docx"])
        #expect(report.lines.contains { $0.contains("thesis.docx") })
    }

    /// Finding 1: a moved folder that shows no trace of an agent is refused.
    @Test func aMovedFolderWithoutATraceOfTheAgentIsRefused() async throws {
        let world = try UninstallWorld(loadJob: false, loginCopy: false)
        defer { world.sandbox.remove() }
        let support = world.paths.supportDirectory
        for name in ["agent.lock", "agent.sock", "agent-state.json", "agent-runs.json"] {
            try FileManager.default.removeItem(at: support.appendingPathComponent(name))
        }
        let before = world.names()
        let survey = UninstallSurvey.make(world.target())
        #expect(survey.problem?.contains("DRIFTGLASS_RUNTIME_DIR") == true)
        #expect(!UninstallView.make({ var state = UninstallState(); state.survey = survey; return state }(), available: true, fileWork: false).canRemove)
        let report = await Uninstaller.perform(world.target(), includeLibrary: true)
        #expect(!report.completed && report.failure == survey.problem)
        #expect(world.names() == before)
        #expect(world.remover.commands.isEmpty && world.trash.moved.isEmpty)
    }

    /// Finding 2 (a): an agent that holds the lock (and does not answer) stops the removal before
    /// the remover and before any file.
    @Test func anAgentHoldingTheLockStopsBeforeTheRemover() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        try Data(oneStore.utf8).write(to: world.paths.webStoreIndex)
        let held = try HeldLock(world.paths.agentLock, pid: 4242)
        defer { held.release() }
        let report = await Uninstaller.perform(world.target(waitSeconds: 0.4), includeLibrary: false)
        #expect(!report.completed)
        #expect(report.failure == Text.uninstallAgentHoldsLock(4242))
        #expect(world.remover.commands.isEmpty)
        #expect(FileManager.default.fileExists(atPath: world.paths.webStoreIndex.path))
        #expect(world.names().contains("agent.sock") && world.names().contains("cache"))
        #expect(world.trash.moved.isEmpty)
    }

    /// Finding 2 (a): status 0 with the agent's "already running" line is not taken as success;
    /// the index of the stores stays.
    @Test func aRemoverThatRemovedNothingIsNotTakenForSuccess() async throws {
        for answer in [CommandResult(status: 0, output: "driftglass-agent: another agent is already running (pid 4242)"),
                       CommandResult(status: 0, output: "removed the web storage of 100\n1 of 2 web data store(s) removed"),
                       CommandResult(status: 0, output: "", timedOut: true)] {
            let world = try UninstallWorld()
            defer { world.sandbox.remove() }
            try Data(oneStore.utf8).write(to: world.paths.webStoreIndex)
            var target = world.target()
            target.runner = AnsweringRemover(answer)
            let report = await Uninstaller.perform(target, includeLibrary: false)
            #expect(!report.completed, "\(answer)")
            #expect(report.failure?.contains("Остальные файлы не удалены") == true, "\(report.failure ?? "")")
            #expect(FileManager.default.fileExists(atPath: world.paths.webStoreIndex.path))
            #expect(world.names().contains("agent.sock"))
            #expect(world.trash.moved.isEmpty)
        }
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        try Data(oneStore.utf8).write(to: world.paths.webStoreIndex)
        var target = world.target()
        target.runner = AnsweringRemover(CommandResult(status: 0, output: "removed the web storage of 100\n1 of 1 web data store(s) removed"))
        let report = await Uninstaller.perform(target, includeLibrary: false)
        #expect(report.completed, "\(report.failure ?? "")")
        #expect(report.lines.contains(Text.uninstallWebStorageRemoved(1)))
    }

    /// Finding 3: a support folder that is a symbolic link is refused before the job is touched.
    @Test func aSupportFolderThatIsALinkIsRefusedBeforeTheJob() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let moved = world.sandbox.root.appendingPathComponent("OtherDisk/Driftglass", isDirectory: true)
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: world.paths.supportDirectory, to: moved)
        try FileManager.default.createSymbolicLink(at: world.paths.supportDirectory, withDestinationURL: moved)
        let countBefore = try FileManager.default.contentsOfDirectory(atPath: moved.path).count
        let survey = UninstallSurvey.make(world.target())
        #expect(survey.problem?.contains("символическая ссылка") == true)
        #expect(survey.problem?.contains(LaunchFactsCollector.mask(moved.path, identity: .current)) == true)
        var state = UninstallState()
        state.survey = survey
        #expect(!UninstallView.make(state, available: true, fileWork: false).canRemove)
        let report = await Uninstaller.perform(world.target(), includeLibrary: false)
        #expect(!report.completed && report.failure == survey.problem)
        #expect(world.launchd.job(world.manager.target) != nil, "the job is still loaded")
        #expect(FileManager.default.fileExists(atPath: world.manager.loginFile.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.path).count == countBefore)
        #expect(world.remover.commands.isEmpty && world.trash.moved.isEmpty)
    }

    /// Finding 5: a bundle on a read-only volume, or translocated, is refused before anything goes.
    @Test func aBundleThatCannotGoToTheTrashRefusesEverything() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        var target = world.target()
        target.volumeIsReadOnly = { _ in true }
        let survey = UninstallSurvey.make(target)
        #expect(survey.problem == Text.uninstallReadOnlyVolume(LaunchFactsCollector.mask(world.bundle.standardizedFileURL.path, identity: .current)))
        let report = await Uninstaller.perform(target, includeLibrary: false)
        #expect(!report.completed && report.failure == survey.problem)
        #expect(world.launchd.job(world.manager.target) != nil)
        #expect(world.names().contains("agent.sock"))
        #expect(world.trash.moved.isEmpty)

        try world.sandbox.file("AppTranslocation/ABC/d/Driftglass.app/Contents/Info.plist", UninstallWorld.infoPlist("local.driftglass.app"))
        let translocated = world.sandbox.root.appendingPathComponent("AppTranslocation/ABC/d/Driftglass.app", isDirectory: true)
        let other = await Uninstaller.perform(world.target(application: translocated), includeLibrary: false)
        #expect(other.failure?.contains("App Translocation") == true)
        #expect(world.launchd.job(world.manager.target) != nil)
    }

    /// Finding 7: what macOS and WebKit keep for Driftglass outside the support folder is named
    /// under «Останется» with its size, and left.
    @Test func filesOutsideTheSupportFolderAreNamedAsStaying() async throws {
        let world = try UninstallWorld()
        defer { world.sandbox.remove() }
        let home = world.sandbox.root.appendingPathComponent("home", isDirectory: true)
        try world.sandbox.file("home/Library/Caches/local.driftglass.app/Cache.db", String(repeating: "c", count: 100))
        try world.sandbox.file("home/Library/WebKit/driftglass-agent/WebsiteDataStore/x/data", String(repeating: "w", count: 200))
        try world.sandbox.file("home/Library/Preferences/local.driftglass.app.plist", "p")
        try world.sandbox.file("home/Library/Caches/com.example.other/keep", "not ours")
        let survey = UninstallSurvey.make(world.target(home: home))
        #expect(survey.outside.map(\.path.lastPathComponent) == ["local.driftglass.app.plist", "local.driftglass.app", "driftglass-agent"])
        #expect(survey.outside.map(\.bytes) == [1, 100, 200])
        var state = UninstallState()
        state.survey = survey
        let view = UninstallView.make(state, available: true, fileWork: false)
        let line = view.stays.first { $0.text == Text.uninstallOutsideStays }
        #expect(line?.detail?.contains("WebKit/driftglass-agent") == true)
        #expect(line?.detail?.contains("com.example.other") == false)
        let report = await Uninstaller.perform(world.target(home: home), includeLibrary: false)
        #expect(report.completed, "\(report.failure ?? "")")
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Library/Caches/local.driftglass.app/Cache.db").path))
    }
}

@Suite @MainActor struct UninstallReviewModelTests {
    private func target(_ fixture: ModelFixture, remover: any CommandRunning) throws -> (UninstallTarget, AgentJobManager) {
        let launchd = FakeLaunchd()
        let agentPath = fixture.sandbox.root.appendingPathComponent("Driftglass.app/Contents/Helpers/driftglass-agent")
        try fixture.sandbox.file("Driftglass.app/Contents/Helpers/driftglass-agent", "#!/bin/sh\nexit 0\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agentPath.path)
        let label = "local.driftglass.agent.dev-review"
        let paths = fixture.sandbox.paths
        let manager = AgentJobManager(job: AgentJobDescription.make(paths: paths, agentPath: agentPath.path, label: label),
                                      descriptionFile: paths.jobDescription(label: label), loginFile: paths.loginJobDescription(label: label),
                                      domain: "gui/502", runner: launchd, pollInterval: 0.01)
        _ = try manager.ensureRunning()
        let agent = JobBoundAgent(launchd: launchd, target: manager.target)
        return (UninstallTarget(paths: paths, jobs: manager, transport: agent, application: nil, applicationIdentifier: "local.driftglass.app",
                                runner: remover, trash: { _ in nil }, waitSeconds: 1), manager)
    }

    private func waitUntilWorking(_ model: AppModel) async {
        for _ in 0..<200 where !model.uninstall.working { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    /// Finding 4: a quit while the removal runs is held, and goes on when the removal has stopped.
    @Test func aQuitDuringTheRemovalWaitsForItsEnd() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        let remover = AnsweringRemover(CommandResult(status: 1, output: "busy"), delay: 0.6)
        fixture.model.uninstallTarget = try target(fixture, remover: remover).0
        var quits = 0
        var finished = 0
        fixture.model.onQuitReady = { quits += 1 }
        fixture.model.onUninstalled = { _ in finished += 1 }
        fixture.model.perform(.surveyUninstall)
        await fixture.model.waitUntilIdle()
        let task = fixture.model.perform(.uninstall)
        await waitUntilWorking(fixture.model)
        #expect(fixture.model.uninstall.working)
        #expect(fixture.model.answerQuit() == .afterRemoval)
        #expect(fixture.model.answerQuit() == .afterRemoval, "a second request is held too")
        #expect(fixture.model.message?.text == Text.quitWaitsForUninstall)
        #expect(quits == 0)
        await task.value
        #expect(!fixture.model.uninstall.working && finished == 0)
        #expect(quits == 1)
        #expect(!fixture.model.quitHeldForRemoval)
        #expect(fixture.model.answerQuit() == .now)
    }

    @Test func aQuitDuringACompleteRemovalEndsThroughItsOwnEnd() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        let remover = AnsweringRemover(CommandResult(status: 0, output: "0 of 0 web data store(s) removed"), delay: 0.6)
        fixture.model.uninstallTarget = try target(fixture, remover: remover).0
        var quits = 0
        var finished = 0
        fixture.model.onQuitReady = { quits += 1 }
        fixture.model.onUninstalled = { _ in finished += 1 }
        fixture.model.perform(.surveyUninstall)
        await fixture.model.waitUntilIdle()
        let task = fixture.model.perform(.uninstall)
        await waitUntilWorking(fixture.model)
        #expect(fixture.model.answerQuit() == .afterRemoval)
        await task.value
        #expect(finished == 1 && quits == 0)
    }
}
