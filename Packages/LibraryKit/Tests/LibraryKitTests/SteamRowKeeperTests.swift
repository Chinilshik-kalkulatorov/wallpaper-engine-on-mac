import Darwin
import Foundation
import Testing
@testable import LibraryKit

// 1.1.1, the Steam row keeps itself: the lock of every patch and unpatch, the keeper's decisions on
// a fake clock, its settings, log and window opener, `watch` as a program on fake roots. Steam
// roots are temporary folders with synthetic application cache files (SteamRowTests.swift);
// nothing here reads or writes a real Steam folder, starts the window application or runs
// /usr/bin/open (a recording stand-in takes its place).

/// The package's own build of the helper (swift test builds it with the tests).
func builtSteamRowHelper() -> String {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".build/debug/driftglass-steamrow").path
}

/// An environment for a child process with nothing of the caller's Driftglass variables.
func cleanEnvironment(_ extra: [String: String] = [:]) -> [String: String] {
    var environment: [String: String] = [:]
    for name in ["PATH", "HOME", "TMPDIR", "USER", "LOGNAME"] {
        if let value = ProcessInfo.processInfo.environment[name] { environment[name] = value }
    }
    return environment.merging(extra) { $1 }
}

func waitUntil(seconds: Double, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        usleep(20_000)
    }
    return condition()
}

// MARK: The lock

@Suite(.serialized) struct SteamRowLockTests {
    final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [SteamRowReport] = []
        func add(_ report: SteamRowReport) { lock.lock(); list.append(report); lock.unlock() }
        var all: [SteamRowReport] { lock.lock(); defer { lock.unlock() }; return list }
    }

    @Test func twoPatchersAtOnceEndWithOnePatchACorrectFileAndCorrectBackups() throws {
        let scratch = Scratch("rowlock")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let original = try Data(contentsOf: steam.appInfoURL)
        // Each patcher dawdles inside the lock after reading: without the lock both would read the
        // unpatched file and both would write.
        let results = Results()
        let group = DispatchGroup()
        for index in 0..<2 {
            group.enter()
            DispatchQueue.global().async {
                var configuration = steam.gate(now: Date(timeIntervalSince1970: 1_800_000_000 + Double(index))).configuration
                configuration.whileLocked = { usleep(300_000) }
                results.add(SteamRowGate(configuration).patch())
                group.leave()
            }
        }
        #expect(group.wait(timeout: .now() + 30) == .success)
        #expect(results.all.map(\.result.rawValue).sorted() == ["already", "patched"], "\(results.all)")
        let file = try AppInfoFile(data: try Data(contentsOf: steam.appInfoURL))
        #expect(try AppInfoRowPatch.state(of: file, executable: SteamRowGate.launcherName).patched)
        #expect(file.entriesWithWrongDigest().isEmpty)
        // One launch entry for macOS, not two.
        let entry = try #require(file.entry(431_960))
        let tree = try file.tree(of: entry)
        let config = try #require(tree[0].children?.first { file.keyName($0.key) == "config" })
        let launch = try #require(config.children?.first { file.keyName($0.key) == "launch" }?.children)
        #expect(launch.count == 3)
        #expect(steam.backups.count == 1)
        let backup = steam.support.appendingPathComponent("steam-backup").appendingPathComponent(try #require(steam.backups.first))
        #expect(try Data(contentsOf: backup) == original)
        #expect(exists(steam.support.appendingPathComponent("steam-backup/patch.lock")))
        // The undo, by two at once as well: one undoes, the other finds nothing to undo.
        let undo = Results()
        for index in 0..<2 {
            group.enter()
            DispatchQueue.global().async {
                var configuration = steam.gate(now: Date(timeIntervalSince1970: 1_800_000_100 + Double(index))).configuration
                configuration.whileLocked = { usleep(300_000) }
                undo.add(SteamRowGate(configuration).unpatch())
                group.leave()
            }
        }
        #expect(group.wait(timeout: .now() + 30) == .success)
        #expect(undo.all.map(\.result.rawValue).sorted() == ["already", "unpatched"], "\(undo.all)")
        #expect(try Data(contentsOf: steam.appInfoURL) == original)
        #expect(steam.backups.count == 2)
    }

    @Test func twoHelperProcessesAtOnceEndWithOnePatch() throws {
        let helper = builtSteamRowHelper()
        try #require(FileManager.default.isExecutableFile(atPath: helper), "build the package first: \(helper)")
        for round in 0..<3 {
            let scratch = Scratch("rowlock")
            defer { scratch.remove() }
            let steam = FakeRowSteam(scratch)
            let environment = cleanEnvironment(["DRIFTGLASS_STEAMROW_TEST_RUNNING": "0"])
            var processes: [(Process, Pipe)] = []
            for _ in 0..<2 {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: helper)
                process.arguments = ["patch", "--json", "--steam-root", steam.root.path, "--support-dir", steam.support.path, "--bundle", "/Applications/Invented.app"]
                process.environment = environment
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                processes.append((process, pipe))
            }
            for (process, _) in processes { try process.run() }
            var results: [String] = []
            for (process, pipe) in processes {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                results.append(object?["result"] as? String ?? "?")
                #expect(process.terminationStatus == 0)
            }
            #expect(results.sorted() == ["already", "patched"], "round \(round): \(results)")
            #expect(steam.backups.count == 1, "round \(round)")
            #expect(steam.gate().status().patched)
        }
    }

    /// A process that holds the lock with flock(2) until it is killed.
    final class Holder {
        let process = Process()
        init(_ lock: URL) throws {
            try FileManager.default.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true)
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = ["-e", "use Fcntl qw(:flock); open(my $f, '>>', $ARGV[0]) or die; flock($f, LOCK_EX) or die; $| = 1; print \"locked\\n\"; sleep 60;", lock.path]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            _ = pipe.fileHandleForReading.availableData   // "locked"
        }
        func kill() {
            if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }
    }

    @Test func aHeldLockMakesPatchWaitStatusDoesNotAndADeadHolderReleasesIt() throws {
        let scratch = Scratch("rowlock")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let before = steam.everything()
        let holder = try Holder(steam.support.appendingPathComponent("steam-backup/patch.lock"))
        defer { holder.kill() }
        var configuration = steam.gate().configuration
        configuration.lockTimeout = 0.5
        let started = Date()
        let refused = SteamRowGate(configuration).patch()
        #expect(refused.result == .failed && refused.detail?.contains("held the lock") == true, "\(refused)")
        #expect(Date().timeIntervalSince(started) >= 0.45)
        #expect(steam.everything() == before && steam.backups.isEmpty)
        #expect(SteamRowGate(configuration).unpatch().result == .failed)
        // status takes no lock.
        let look = Date()
        #expect(SteamRowGate(configuration).status().result == .ok)
        #expect(Date().timeIntervalSince(look) < 0.4)
        // A holder that dies releases the lock: the kernel does it.
        holder.kill()
        #expect(SteamRowGate(configuration).patch().result == .patched)
    }

    @Test func aFileThatDoesNotParseIsARetryableStatus() throws {
        let scratch = Scratch("rowlock")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let bytes = SyntheticAppInfo().standardFile()
        // Cut in the middle, as a reader could find a file being written in place.
        write(Data(bytes.prefix(bytes.count / 2)), to: steam.appInfoURL)
        let cut = steam.gate().status()
        #expect(cut.result == .formatChanged && cut.changeNumber == nil && cut.isRetryable)
        try FileManager.default.removeItem(at: steam.appInfoURL)
        let gone = steam.gate().status()
        #expect(gone.result == .failed && gone.isRetryable)
        #expect(steam.gate().applicationCacheStamp() == nil)
        write(Data(bytes), to: steam.appInfoURL)
        let good = steam.gate().status()
        #expect(good.result == .ok && !good.isRetryable)
        // The JSON keeps its eight names.
        let object = try #require(try JSONSerialization.jsonObject(with: Data(cut.json.utf8)) as? [String: Any])
        #expect(object.count == 8 && object["isRetryable"] == nil)
        // The stamp follows the file.
        let first = try #require(steam.gate().applicationCacheStamp())
        #expect(first.size == Int64(bytes.count) && steam.gate().applicationCacheStamp() == first)
        write(Data(bytes + [0]), to: steam.appInfoURL)
        #expect(steam.gate().applicationCacheStamp() != first)
    }
}

// MARK: The keeper on a fake clock

/// The world the keeper sees, under the test's control.
final class KeeperWorld {
    var now: Double = 100
    var clients: [ProcessList.Entry]? = []
    var stamp: SteamRowGate.FileStamp? = KeeperWorld.stamp(1)
    var installed = true
    var patched = true
    var change = 7
    var unreadable = false
    /// What a patch with no client answers: `.patched` patches (or `already`); others fail.
    var patchAnswer: SteamRowReport.Result = .patched
    var settings = SteamRowSettings()
    var tellFailure: String?
    /// What the content log says about Steam's own update of Wallpaper Engine.
    var update: SteamRowUpdateState = .idle
    /// 1.1.1 touch-up, the attach: the agent's process, whether Steam lists the app as running,
    /// a restart of Steam by the program, what an attach answers.
    var agent: ProcessList.Entry?
    var rowRunning: Bool? = false
    var restarting = false
    var attachFailure: String?
    var calls: [(time: Double, name: String)] = []
    var lines: [String] = []

    static func stamp(_ number: Int64) -> SteamRowGate.FileStamp {
        SteamRowGate.FileStamp(size: 1000 + number, modified: number, inode: 1, device: 1)
    }

    func report(_ result: SteamRowReport.Result) -> SteamRowReport {
        SteamRowReport(installed: installed, patched: patched, steamRunning: !(clients ?? [ProcessList.Entry(pid: 0, started: 0)]).isEmpty,
                       changeNumber: change, launcher: .present, result: result, detail: nil, backup: nil)
    }

    func times(_ name: String) -> [Double] { calls.filter { $0.name == name }.map(\.time) }

    var dependencies: SteamRowKeeper.Dependencies {
        SteamRowKeeper.Dependencies(
            now: { self.now },
            clients: { self.clients },
            stamp: {
                self.calls.append((self.now, "stamp"))
                return self.stamp
            },
            status: {
                self.calls.append((self.now, "status"))
                if self.unreadable {
                    return SteamRowReport(installed: self.installed, patched: false, steamRunning: true, changeNumber: nil, launcher: .present,
                                          result: .formatChanged, detail: "truncated", backup: nil)
                }
                return self.report(.ok)
            },
            patch: {
                self.calls.append((self.now, "patch"))
                if !(self.clients ?? [ProcessList.Entry(pid: 0, started: 0)]).isEmpty || self.patchAnswer == .steamRunning {
                    return self.report(.steamRunning)
                }
                guard self.installed else { return self.report(.notInstalled) }
                guard self.patchAnswer == .patched else {
                    var failed = self.report(self.patchAnswer)
                    failed.changeNumber = nil
                    failed.detail = "invented failure"
                    return failed
                }
                if self.patched { return self.report(.already) }
                self.patched = true
                return self.report(.patched)
            },
            settings: { self.settings },
            tellWindow: {
                self.calls.append((self.now, "tell"))
                return self.tellFailure
            },
            log: { self.lines.append($0) },
            updateState: {
                self.calls.append((self.now, "update"))
                return self.update
            },
            agentProcess: { self.agent },
            rowAppRunning: { self.rowRunning },
            attach: {
                self.calls.append((self.now, "attach"))
                return self.attachFailure
            },
            restartUnderWay: { self.restarting })
    }

    /// Ticks and sleeps as the program does, until the clock passes `end`; the stop, if any.
    @discardableResult
    func drive(_ keeper: inout SteamRowKeeper, until end: Double) -> SteamRowKeeper.Step? {
        while now < end {
            let step = keeper.tick()
            switch step {
            case .stop: return step
            case .wait(let seconds):
                #expect(seconds <= keeper.timings.poll + 0.0001 && seconds >= 0)
                now += max(seconds, 0.001)
            }
        }
        return nil
    }

    func count(_ name: String, from start: Double, to end: Double) -> Int {
        times(name).filter { $0 >= start && $0 < end }.count
    }
}

@Suite struct SteamRowKeeperTests {
    let client = ProcessList.Entry(pid: 4242, started: 1_800_000_000)

    @Test func atItsStartWithoutAClientItPatchesAtOnceAndThenOnlyReadsTheProcessList() {
        let world = KeeperWorld()
        world.patched = false
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 300)
        #expect(world.times("patch") == [100])
        #expect(world.times("status").isEmpty && world.times("stamp").isEmpty && world.times("tell").isEmpty)
        #expect(world.patched)
        #expect(world.lines.first?.hasPrefix("keeper started") == true)
        #expect(world.lines.contains { $0.hasPrefix("patch: patched, change 7") })
    }

    @Test func theLastClientEndingBringsAPatchWithinTwoSeconds() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = true
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 140)
        #expect(world.times("patch").isEmpty)
        // Valve's record replaced the patch while it ran; the client writes it at exit and ends.
        world.patched = false
        world.clients = []
        let ended = world.now
        world.drive(&keeper, until: 200)
        let patches = world.times("patch")
        #expect(patches.count == 1)
        #expect(patches.allSatisfy { $0 >= ended && $0 <= ended + 2.0001 }, "\(patches), ended \(ended)")
        #expect(world.lines.contains("client ended: pid 4242"))
        // Several clients: the run ends with the last one.
        world.clients = [client, ProcessList.Entry(pid: 4243, started: 1_800_000_100)]
        world.drive(&keeper, until: 220)
        world.clients = [ProcessList.Entry(pid: 4243, started: 1_800_000_100)]
        world.patched = false
        world.drive(&keeper, until: 240)
        // The oldest ended, another one still runs: a new run, no patch.
        #expect(world.times("patch").count == 1)
        world.clients = []
        let last = world.now
        world.drive(&keeper, until: 260)
        #expect(world.times("patch").count == 2 && world.times("patch")[1] <= last + 2.0001)
    }

    @Test func atMostOneAttemptInTenSeconds() {
        let world = KeeperWorld()
        world.patched = false
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 103)
        #expect(world.times("patch") == [100])
        world.clients = [client]
        world.drive(&keeper, until: 105)
        world.patched = false
        world.clients = []
        world.drive(&keeper, until: 140)
        let patches = world.times("patch")
        #expect(patches.count == 2)
        #expect(patches.count == 2 && abs(patches[1] - 110) < 0.06, "\(patches)")
    }

    @Test func aFailedAttemptIsTriedAgainAfterSixtySecondsWhileTheClientStaysClosed() {
        let world = KeeperWorld()
        world.patched = false
        world.patchAnswer = .failed
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 230)
        let failures = world.times("patch")
        #expect(failures.count == 3)
        for (index, time) in failures.enumerated() { #expect(abs(time - (100 + 60 * Double(index))) < 0.06, "\(failures)") }
        // A format change is a failure too; then it works.
        world.patchAnswer = .formatChanged
        world.drive(&keeper, until: 290)
        #expect(world.times("patch").count == 4)
        world.patchAnswer = .patched
        world.drive(&keeper, until: 400)
        #expect(world.times("patch").count == 5 && world.patched)
        #expect(world.lines.filter { $0.hasPrefix("patch: failed") }.count == 3)
    }

    @Test func aFailureThenAClientRunAndItsEndBringTheNextAttemptAtOnce() {
        let world = KeeperWorld()
        world.patched = false
        world.patchAnswer = .failed
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 120)
        world.clients = [client]
        world.drive(&keeper, until: 150)
        // No attempt while it runs, though the 60 s are over.
        #expect(world.times("patch") == [100])
        world.patchAnswer = .patched
        world.clients = []
        let ended = world.now
        world.drive(&keeper, until: 170)
        #expect(world.times("patch").count == 2 && world.times("patch")[1] <= ended + 2.0001)
    }

    @Test func aClientThatStartedMeanwhileIsTriedAgainAfterTenSeconds() {
        let world = KeeperWorld()
        world.patched = false
        world.patchAnswer = .steamRunning
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 125)
        let attempts = world.times("patch")
        #expect(attempts.count == 3 && abs(attempts[1] - 110) < 0.06 && abs(attempts[2] - 120) < 0.06, "\(attempts)")
    }

    @Test func aRowThatIsNotInstalledIsNotTriedAgain() {
        let world = KeeperWorld()
        world.installed = false
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 400)
        #expect(world.times("patch") == [100])
        #expect(world.lines.contains { $0.hasPrefix("patch: not-installed") })
    }

    @Test func whileAClientRunsItLooksAtStartFiveSecondsLaterAndOnChangeOnly() {
        let world = KeeperWorld()
        world.clients = [client]
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 120)
        let looks = world.times("status")
        #expect(looks.count == 2 && looks[0] == 100 && abs(looks[1] - 105) < 0.06, "\(looks)")
        // A stat every 2 s.
        let stats = world.count("stamp", from: 100, to: 120)
        #expect(stats >= 10 && stats <= 13, "\(stats)")
        // The client writes the file: parsed within 2 s.
        world.stamp = KeeperWorld.stamp(2)
        let changed = world.now
        world.drive(&keeper, until: 150)
        let after = world.times("status").filter { $0 >= changed }
        #expect(after.count == 1 && after[0] <= changed + 2.0001, "\(after)")
        #expect(world.times("patch").isEmpty)
        // A new client run: looked at 5 s after it was seen.
        world.clients = [ProcessList.Entry(pid: 5000, started: 1_800_000_500)]
        let started = world.now
        world.drive(&keeper, until: 170)
        let newRun = world.times("status").filter { $0 >= started }
        #expect(newRun.count == 1 && newRun.allSatisfy { $0 >= started + 4.99 && $0 <= started + 5.0001 }, "\(newRun) from \(started)")
        #expect(world.lines.contains("client started: pid 5000"))
    }

    @Test func aFileThatDoesNotParseIsLookedAtAgainTwoSecondsLaterOncePerChange() {
        let world = KeeperWorld()
        world.clients = [client]
        world.unreadable = true
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 104)
        // At the start, 2 s later, and the look 5 s after the run start.
        var looks = world.times("status")
        #expect(looks.count == 2 && looks[0] == 100 && abs(looks[1] - 102) < 0.06, "\(looks)")
        world.drive(&keeper, until: 130)
        looks = world.times("status")
        #expect(looks.count == 3 && abs(looks[2] - 105) < 0.06, "\(looks)")
        // The file changes and still does not parse: again at the change and 2 s after.
        world.stamp = KeeperWorld.stamp(3)
        let changed = world.now
        world.drive(&keeper, until: 160)
        let after = world.times("status").filter { $0 >= changed }
        #expect(after.count == 2 && after[1] - after[0] > 1.99 && after[1] - after[0] < 2.06, "\(after)")
        #expect(world.lines.contains { $0.contains("looked at again in 2 s") })
        #expect(world.lines.contains { $0.contains("looked at again when the file changes") })
        // Written at last.
        world.unreadable = false
        world.patched = false
        world.stamp = KeeperWorld.stamp(4)
        world.drive(&keeper, until: 170)
        #expect(world.times("tell").count == 1)
    }

    @Test func aResetTellsTheWindowOncePerClientRunAndChangeNumber() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = false
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 160)
        #expect(world.times("tell") == [100])
        #expect(world.lines.contains("reset found: change 7, client pid 4242"))
        #expect(world.lines.contains("window told: change 7, onReset ask"))
        // Another record of Valve's while it runs: told again.
        world.change = 8
        world.stamp = KeeperWorld.stamp(5)
        world.drive(&keeper, until: 180)
        #expect(world.times("tell").count == 2)
        // The same file looked at again tells nothing.
        world.stamp = KeeperWorld.stamp(6)
        world.drive(&keeper, until: 200)
        #expect(world.times("tell").count == 2)
        // The same pid with another start is another run.
        world.clients = [ProcessList.Entry(pid: 4242, started: 1_800_000_900)]
        world.drive(&keeper, until: 220)
        #expect(world.times("tell").count == 3)
        // A patched row and a row that is not installed tell nothing.
        world.clients = [ProcessList.Entry(pid: 7000, started: 1_800_001_000)]
        world.patched = true
        world.drive(&keeper, until: 240)
        world.patched = false
        world.installed = false
        world.clients = [ProcessList.Entry(pid: 7001, started: 1_800_001_100)]
        world.drive(&keeper, until: 260)
        #expect(world.times("tell").count == 3)
    }

    @Test func theSettingsDecideWhetherAndHowTheWindowIsTold() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = false
        world.settings = SteamRowSettings(keep: true, onReset: .nothing)
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 120)
        #expect(world.times("tell").isEmpty)
        #expect(world.lines.contains("window not told: onReset is nothing"))
        // Read at each event: the next run, with «Перезапускать Steam сразу».
        world.settings.onReset = .restart
        world.clients = [ProcessList.Entry(pid: 4300, started: 1_800_000_300)]
        world.tellFailure = "invented: open ended with status 1"
        world.drive(&keeper, until: 140)
        #expect(world.times("tell").count == 1)
        #expect(world.lines.contains("window could not be told: invented: open ended with status 1"))
    }

    @Test func keepOffEndsTheKeeperAtAnEvent() {
        do {
            let world = KeeperWorld()
            world.settings.keep = false
            var keeper = SteamRowKeeper(dependencies: world.dependencies)
            guard case .stop(let reason)? = world.drive(&keeper, until: 110) else {
                Issue.record("no stop")
                return
            }
            #expect(reason.contains("keep is off"))
            #expect(world.calls.isEmpty && world.lines == [reason])
        }
        let world = KeeperWorld()
        world.clients = [client]
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 120)
        world.settings.keep = false
        // No event, no reading: it goes on.
        #expect(world.drive(&keeper, until: 140) == nil)
        world.clients = []
        world.patched = false
        let step = world.drive(&keeper, until: 160)
        #expect(step.map { if case .stop = $0 { return true } else { return false } } == true)
        #expect(world.times("patch").isEmpty && !world.patched)
        #expect(world.lines.last?.contains("(at client ended)") == true)
    }

    @Test func anUnreadableProcessTableWritesNothingAndIsLoggedOnce() {
        let world = KeeperWorld()
        world.clients = nil
        world.patched = false
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 200)
        #expect(world.times("patch").isEmpty && world.times("status").isEmpty)
        #expect(world.lines.filter { $0.hasPrefix("process table unreadable") }.count == 1)
        world.clients = []
        world.drive(&keeper, until: 210)
        #expect(world.times("patch").count == 1)
        #expect(world.lines.contains("process table readable again"))
    }

    // MARK: 1.1.1 touch-up (2026-12-11): not in the middle of Steam's update of Wallpaper Engine

    /// The owner's screen of 2026-12-11: Valve's new build brought a new record at the client's
    /// start, Steam downloaded the update, and the question came while it ran. Now the window is
    /// told when the update has ended (the content log is looked at every 5 s meanwhile).
    @Test func aResetWhileSteamUpdatesWallpaperEngineIsToldWhenTheUpdateHasEnded() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = false
        world.update = .active
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 160)
        #expect(world.times("tell").isEmpty)
        #expect(world.lines.contains("reset found: change 7, client pid 4242"))
        #expect(world.lines.filter { $0 == "Steam is updating Wallpaper Engine: the window is told when the update has ended" }.count == 1)
        // The log is looked at every 5 s, not every 2 s, and the cache only on its stamp.
        let checks = world.count("update", from: 100, to: 160)
        #expect(checks >= 11 && checks <= 13, "\(checks)")
        #expect(world.times("status").count == 2, "\(world.times("status"))")
        world.update = .idle
        let ended = world.now
        world.drive(&keeper, until: 200)
        let tells = world.times("tell")
        #expect(tells.count == 1 && tells.allSatisfy { $0 >= ended && $0 <= ended + 5.0001 }, "\(tells), ended \(ended)")
        #expect(world.lines.contains("Steam's update of Wallpaper Engine has ended"))
        #expect(world.lines.contains("window told: change 7, onReset ask"))
        // Once per run and change, as before.
        world.drive(&keeper, until: 260)
        #expect(world.times("tell").count == 1)
    }

    @Test func anUpdateThatIsOnlyRequiredIsWaitedForAtMostSixtySeconds() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = false
        world.update = .required
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 200)
        let tells = world.times("tell")
        #expect(tells.count == 1 && abs((tells.first ?? 0) - 160) < 0.06, "\(tells)")
        #expect(world.lines.contains { $0.hasPrefix("Steam says Wallpaper Engine needs an update: the window waits up to 60 s") })
        #expect(world.lines.contains("Steam did not start the update of Wallpaper Engine within 60 s: the window is told"))
    }

    @Test func aRequiredUpdateThatStartsIsWaitedForToTheEnd() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = false
        world.update = .required
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 110)
        // The scheduler queues it after 10 s; the download takes long.
        world.update = .active
        world.drive(&keeper, until: 400)
        #expect(world.times("tell").isEmpty)
        world.update = .idle
        let ended = world.now
        world.drive(&keeper, until: 420)
        #expect(world.times("tell").count == 1 && world.times("tell")[0] <= ended + 5.0001)
    }

    @Test func aClientThatEndsDuringTheUpdateTakesTheQuestionWithItAndTheRepairPatches() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = false
        world.update = .active
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 150)
        world.clients = []
        let ended = world.now
        world.update = .idle
        world.drive(&keeper, until: 200)
        #expect(world.times("tell").isEmpty)
        #expect(world.times("patch").count == 1 && world.times("patch")[0] <= ended + 2.0001)
        #expect(world.patched)
        let index = world.lines.firstIndex(of: "client ended: pid 4242")
        #expect(index != nil && world.lines.indices.contains((index ?? 0) + 1)
            && world.lines[(index ?? 0) + 1] == "the question about the reset is dropped: the client ended (the repair patches)", "\(world.lines)")
    }

    @Test func anUnreadableLogOrNoUpdateTellsAtOnceAndNothingNeverWaits() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = false
        world.update = .unknown("invented: unreadable")
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 104)
        #expect(world.times("tell") == [100])
        #expect(world.lines.contains("whether Steam updates Wallpaper Engine cannot be told (invented: unreadable): the window is told"))
        // «Ничего не делать»: not told, and the log of updates is not even read.
        let quiet = KeeperWorld()
        quiet.clients = [client]
        quiet.patched = false
        quiet.update = .active
        quiet.settings = SteamRowSettings(keep: true, onReset: .nothing)
        var other = SteamRowKeeper(dependencies: quiet.dependencies)
        quiet.drive(&other, until: 130)
        #expect(quiet.times("tell").isEmpty && quiet.times("update").isEmpty)
        #expect(quiet.lines.filter { $0 == "window not told: onReset is nothing" }.count == 1)
        // No update at all: told at the first look, as before the touch-up.
        let plain = KeeperWorld()
        plain.clients = [client]
        plain.patched = false
        var third = SteamRowKeeper(dependencies: plain.dependencies)
        plain.drive(&third, until: 104)
        #expect(plain.times("tell") == [100])
        #expect(!plain.lines.contains { $0.contains("updating") || $0.contains("has ended") })
    }

    @Test func theRowPatchedAgainDropsTheWait() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = false
        world.update = .active
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 130)
        // Somebody patched it (the window's restart, say) and the file changed.
        world.patched = true
        world.stamp = KeeperWorld.stamp(9)
        world.drive(&keeper, until: 140)
        world.update = .idle
        world.drive(&keeper, until: 180)
        #expect(world.times("tell").isEmpty)
        #expect(world.lines.contains("the question about the reset is dropped: the row is patched again"))
    }

    // MARK: 1.1.1 touch-up: Steam stands for the wallpapers

    @Test func theWallpapersPlayingAndSteamNotListingThemBringOneAttachAfterTheClientSettled() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = true
        world.agent = ProcessList.Entry(pid: 900, started: 1_800_000_500)
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 107)
        #expect(world.times("attach").isEmpty, "not before the client settled (8 s)")
        world.drive(&keeper, until: 110)
        #expect(world.times("attach").count == 1 && abs(world.times("attach")[0] - 108) < 0.06, "\(world.times("attach"))")
        #expect(world.lines.contains { $0.hasPrefix("attach: the wallpapers play (agent pid 900)") })
        // Steam lists it now: nothing more.
        world.rowRunning = true
        world.drive(&keeper, until: 200)
        #expect(world.times("attach").count == 1)
        // He closed the window of his «ЗАПУСТИТЬ» (the launcher ended) while the wallpapers play: again.
        world.rowRunning = false
        let closed = world.now
        world.drive(&keeper, until: closed + 12)
        #expect(world.times("attach").count == 2)
    }

    @Test func noAttachWithoutTheAgentOrThePatchOrDuringAnUpdateOrTheProgramsRestart() {
        for blocker in ["no agent", "not patched", "update", "required", "restart", "unknown log", "keep off"] {
            let world = KeeperWorld()
            world.clients = [client]
            world.patched = true
            world.agent = ProcessList.Entry(pid: 900, started: 1)
            switch blocker {
            case "no agent": world.agent = nil
            case "not patched": world.patched = false
            case "update": world.update = .active
            case "required": world.update = .required
            case "restart": world.restarting = true
            case "unknown log": world.rowRunning = nil
            default: world.settings = SteamRowSettings(keep: false, onReset: .ask)
            }
            var keeper = SteamRowKeeper(dependencies: world.dependencies)
            world.drive(&keeper, until: 200)
            #expect(world.times("attach").isEmpty, "\(blocker): \(world.times("attach"))")
        }
    }

    @Test func threeQuickTriesThenFurtherApartAndANewAgentStartsThemAgain() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = true
        world.agent = ProcessList.Entry(pid: 900, started: 1)
        world.attachFailure = "invented: Steam said no"
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 280)
        let tries = world.times("attach")
        #expect(tries.count == 3 && abs(tries[1] - tries[0] - 30) < 0.1 && abs(tries[2] - tries[1] - 30) < 0.1, "\(tries)")
        #expect(world.lines.filter { $0.hasPrefix("attach failed: invented") }.count == 3)
        #expect(world.lines.filter { $0.hasPrefix("attach: 3 tries made") }.count == 1)
        // Review fix: no giving up for the client run (a client at its sign-in starts nothing):
        // 2 min after the third try, then 5 min after that.
        world.drive(&keeper, until: tries[2] + 121)
        #expect(world.times("attach").count == 4 && abs(world.times("attach")[3] - tries[2] - 120) < 0.2, "\(world.times("attach"))")
        world.drive(&keeper, until: tries[2] + 120 + 299)
        #expect(world.times("attach").count == 4)
        world.drive(&keeper, until: tries[2] + 120 + 301)
        #expect(world.times("attach").count == 5)
        // The agent was started again (his «Выход», then the window): the tries start over at once.
        world.agent = ProcessList.Entry(pid: 901, started: 2)
        world.attachFailure = nil
        let restarted = world.now
        world.drive(&keeper, until: restarted + 11)
        #expect(world.times("attach").count == 6)
    }

    @Test func theWaitsBetweenTriesGrowToAQuarterOfAnHour() {
        #expect([1, 2, 3, 4, 5, 6, 9].map { SteamRowKeeper.attachWait(afterTry: $0, retry: 30) } == [30, 30, 120, 300, 600, 900, 900])
    }

    // MARK: Review fix: Steam's own exit is not «ЗАКРЫТЬ»

    /// The world with the stop's mark of «ЗАКРЫТЬ» and the wall clock on the test's clock.
    final class CloseMark {
        var stoppedAt: Date?
        var restored = 0
        var restoreFailure: String?

        func dependencies(_ world: KeeperWorld) -> SteamRowKeeper.Dependencies {
            var dependencies = world.dependencies
            dependencies.closeStoppedAt = { self.stoppedAt }
            dependencies.clearCloseStopped = { self.stoppedAt = nil }
            dependencies.restoreAgent = {
                self.restored += 1
                return self.restoreFailure
            }
            dependencies.wallNow = { Date(timeIntervalSince1970: 1_800_000_000 + world.now) }
            return dependencies
        }

        func stop(at world: KeeperWorld) { stoppedAt = Date(timeIntervalSince1970: 1_800_000_000 + world.now) }
    }

    @Test func steamQuittingRightAfterTheStopStartsTheWallpapersAgain() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = true
        world.rowRunning = true
        world.agent = ProcessList.Entry(pid: 900, started: 1)
        let mark = CloseMark()
        var keeper = SteamRowKeeper(dependencies: mark.dependencies(world))
        world.drive(&keeper, until: 150)
        // ⌘Q in Steam: the row ends as on «ЗАКРЫТЬ», the launcher stops the wallpapers…
        mark.stop(at: world)
        world.agent = nil
        world.drive(&keeper, until: 161)
        // …and the client is gone 11 s later: it was Steam quitting.
        world.clients = []
        world.drive(&keeper, until: 165)
        #expect(mark.restored == 1 && mark.stoppedAt == nil)
        #expect(world.lines.contains { $0.contains("it was Steam quitting, not the button; the wallpapers are started again") }, "\(world.lines)")
    }

    @Test func aRestartOfSteamQuickerThanOneLookStartsThemAgainToo() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = true
        world.rowRunning = true
        world.agent = ProcessList.Entry(pid: 900, started: 1)
        let mark = CloseMark()
        var keeper = SteamRowKeeper(dependencies: mark.dependencies(world))
        world.drive(&keeper, until: 150)
        mark.stop(at: world)
        world.agent = nil
        world.drive(&keeper, until: 158)
        // Review fix: the new client is already there at the next look (no look without one).
        world.clients = [ProcessList.Entry(pid: 5000, started: 1_800_001_000)]
        world.drive(&keeper, until: 162)
        #expect(mark.restored == 1 && mark.stoppedAt == nil, "\(world.lines)")
    }

    @Test func theButtonKeepsTheWallpapersStoppedAndALaterQuitChangesNothing() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = true
        world.rowRunning = true
        world.agent = ProcessList.Entry(pid: 900, started: 1)
        let mark = CloseMark()
        var keeper = SteamRowKeeper(dependencies: mark.dependencies(world))
        world.drive(&keeper, until: 150)
        mark.stop(at: world)
        world.agent = nil
        world.rowRunning = false
        // The client lives on past 30 s: «ЗАКРЫТЬ» it was; the mark goes, nothing starts.
        world.drive(&keeper, until: 185)
        #expect(mark.stoppedAt == nil && mark.restored == 0)
        world.clients = []
        world.drive(&keeper, until: 200)
        #expect(mark.restored == 0)
        #expect(world.times("attach").isEmpty, "no agent: no attach")
    }

    @Test func aQuitWithTheAgentAlreadyBackOrAFailedStartIsOnlyWritten() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = true
        world.rowRunning = true
        world.agent = ProcessList.Entry(pid: 900, started: 1)
        let mark = CloseMark()
        var keeper = SteamRowKeeper(dependencies: mark.dependencies(world))
        world.drive(&keeper, until: 150)
        mark.stop(at: world)
        world.clients = []
        world.drive(&keeper, until: 155)
        #expect(mark.restored == 0 && mark.stoppedAt == nil)
        #expect(world.lines.contains { $0.contains("it was Steam quitting, and the agent runs already") })
        // Another run: the start fails, and says why.
        world.clients = [ProcessList.Entry(pid: 5000, started: 1_800_001_000)]
        world.drive(&keeper, until: 170)
        mark.stop(at: world)
        world.agent = nil
        mark.restoreFailure = "invented: launchctl said no"
        world.clients = []
        world.drive(&keeper, until: 175)
        #expect(mark.restored == 1)
        #expect(world.lines.contains { $0.contains("they could not be started again: invented: launchctl said no") })
    }

    @Test func aNewClientRunWaitsItsOwnEightSeconds() {
        let world = KeeperWorld()
        world.clients = [client]
        world.patched = true
        world.agent = ProcessList.Entry(pid: 900, started: 1)
        var keeper = SteamRowKeeper(dependencies: world.dependencies)
        world.drive(&keeper, until: 120)
        #expect(world.times("attach").count == 1)
        world.clients = [ProcessList.Entry(pid: 5000, started: 1_800_001_000)]
        let restarted = world.now
        world.drive(&keeper, until: restarted + 7)
        #expect(world.times("attach").count == 1)
        world.drive(&keeper, until: restarted + 10)
        #expect(world.times("attach").count == 2)
    }

    @Test func theUpdateStateIsReadFromTheLastStateLine() {
        #expect(SteamRowUpdateState.of(state: nil) == .idle)
        #expect(SteamRowUpdateState.of(state: "Fully Installed,") == .idle)
        #expect(SteamRowUpdateState.of(state: "Fully Installed,App Running,") == .idle)
        #expect(SteamRowUpdateState.of(state: "Update Required,Fully Installed,") == .required)
        #expect(SteamRowUpdateState.of(state: "Update Required,Fully Installed,Update Queued,") == .active)
        #expect(SteamRowUpdateState.of(state: "Update Required,Fully Installed,Update Queued,Update Running,Update Started,") == .active)
        #expect(SteamRowUpdateState.of(state: "Fully Installed,Update Queued,Update Running,") == .active)
    }

    @Test func theTimingsAreTheContractsAndScale() {
        let timings = SteamRowKeeper.Timings.contract
        #expect(timings.poll == 2 && timings.attemptSpacing == 10 && timings.retryAfterFailure == 60)
        #expect(timings.lookAfterClientStart == 5 && timings.lookAgain == 2)
        #expect(timings.updateRecheck == 5 && timings.requiredGrace == 60)
        #expect(timings.attachDelay == 8 && timings.attachCheck == 10 && timings.attachRetry == 30)
        let fast = timings.scaled(by: 0.05)
        #expect(abs(fast.poll - 0.1) < 1e-9 && abs(fast.retryAfterFailure - 3) < 1e-9 && abs(fast.lookAfterClientStart - 0.25) < 1e-9)
        // The same decisions on a scaled clock.
        let world = KeeperWorld()
        world.patched = false
        world.patchAnswer = .failed
        var keeper = SteamRowKeeper(timings: fast, dependencies: world.dependencies)
        world.drive(&keeper, until: 107.5)
        #expect(world.times("patch").count == 3)
    }
}

// MARK: Settings, log, opener

@Suite struct SteamRowSettingsAndLogTests {
    @Test func theSettingsFileGivesItsMembersAndDefaultsForTheRest() throws {
        let scratch = Scratch("rowset")
        defer { scratch.remove() }
        let support = scratch.sub("support")
        #expect(SteamRowSettings.read(supportDirectory: support) == SteamRowSettings(keep: true, onReset: .ask))
        let file = SteamRowSettings.file(in: support)
        #expect(file.lastPathComponent == "steamrow-settings.json")
        let cases: [(String, SteamRowSettings)] = [
            ("{\"keep\": false, \"onReset\": \"nothing\"}", SteamRowSettings(keep: false, onReset: .nothing)),
            ("{\"onReset\": \"restart\"}", SteamRowSettings(keep: true, onReset: .restart)),
            ("{\"keep\": false}", SteamRowSettings(keep: false, onReset: .ask)),
            ("{\"keep\": \"no\", \"onReset\": \"later\"}", SteamRowSettings()),
            ("{\"keep\": 0, \"onReset\": 3}", SteamRowSettings()),
            ("not json", SteamRowSettings()),
            ("[true]", SteamRowSettings()),
            ("", SteamRowSettings()),
        ]
        for (text, expected) in cases {
            write(text, to: file)
            #expect(SteamRowSettings.read(supportDirectory: support) == expected, "\(text)")
        }
        // Too large, or a link: defaults.
        write("{\"keep\": false}" + String(repeating: " ", count: 70 * 1024), to: file)
        #expect(SteamRowSettings.read(supportDirectory: support) == SteamRowSettings())
        try FileManager.default.removeItem(at: file)
        let elsewhere = scratch.url.appendingPathComponent("elsewhere.json")
        write("{\"keep\": false}", to: elsewhere)
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: elsewhere.path)
        #expect(SteamRowSettings.read(supportDirectory: support) == SteamRowSettings())
        try FileManager.default.removeItem(at: file)
        // Written by the window, read back.
        let chosen = SteamRowSettings(keep: false, onReset: .restart)
        try chosen.write(supportDirectory: support)
        #expect(SteamRowSettings.read(supportDirectory: support) == chosen)
        #expect(readText(file) == "{\"keep\":false,\"onReset\":\"restart\"}\n")
        #expect(SteamRowSettings.OnReset.allCases.map(\.rawValue) == ["ask", "restart", "nothing"])
    }

    @Test func theLogKeepsOneLinePerEventAndOneOlderFile() throws {
        let scratch = Scratch("rowlog")
        defer { scratch.remove() }
        let support = scratch.sub("support")
        let log = SteamRowLog(supportDirectory: support, maximumBytes: 200, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        log.write("client started: pid 1\nsecond line\u{7}")
        let first = try #require(readText(log.file))
        #expect(first == "2027-01-15T08:00:00Z client started: pid 1 second line \n")
        for index in 0..<10 { log.write("event \(index) " + String(repeating: "x", count: 30)) }
        let current = try #require(readText(log.file))
        let older = try #require(readText(log.olderFile))
        #expect(current.utf8.count <= 200 && older.utf8.count <= 200)
        #expect(current.hasSuffix("event 9 " + String(repeating: "x", count: 30) + "\n"))
        #expect(log.file.lastPathComponent == "steamrow.log" && log.olderFile.lastPathComponent == "steamrow.log.1")
        let names = try FileManager.default.contentsOfDirectory(atPath: support.path).sorted()
        #expect(names == ["steamrow.log", "steamrow.log.1"])
        #expect(SteamRowLog.maximumBytes == 1_000_000)
        // A very long event is cut.
        let long = SteamRowLog.line(String(repeating: "y", count: 5000), at: Date(timeIntervalSince1970: 0))
        #expect(long.count == 21 + SteamRowLog.maximumLineCharacters)
    }

    @Test func theOpenerRunsItsToolWithTheResetArgumentsAndSaysWhyNot() throws {
        let scratch = Scratch("rowopen")
        defer { scratch.remove() }
        let record = scratch.url.appendingPathComponent("record")
        let tool = scratch.url.appendingPathComponent("fake-open")
        write("#!/bin/sh\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done >> '\(record.path)'\necho == >> '\(record.path)'\nexit 0\n", to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let bundle = URL(fileURLWithPath: "/Applications/Invented Name.app")
        let opener = SteamRowWindowOpener(tool: tool.path, bundle: bundle)
        #expect(opener.arguments == ["-n", "-a", "/Applications/Invented Name.app", "--args", "--steam-row-reset"])
        #expect(opener.open() == nil)
        #expect(readText(record) == "-n\n-a\n/Applications/Invented Name.app\n--args\n--steam-row-reset\n==\n")
        #expect(SteamRowWindowOpener(bundle: bundle).tool == "/usr/bin/open")
        let failing = scratch.url.appendingPathComponent("failing-open")
        write("#!/bin/sh\necho 'invented refusal' >&2\nexit 3\n", to: failing)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: failing.path)
        #expect(SteamRowWindowOpener(tool: failing.path, bundle: bundle).open() == "\(failing.path) ended with status 3: invented refusal")
        #expect(SteamRowWindowOpener(tool: scratch.url.appendingPathComponent("missing").path, bundle: bundle).open()?.contains("could not be started") == true)
    }
}

// MARK: `watch`

@Suite(.serialized) struct SteamRowWatchTests {
    func environment(_ scratch: Scratch, variables: [String: String] = [:], executable: String = "/tmp/build/driftglass-steamrow") -> SteamRowCommand.Environment {
        var environment = SteamRowCommand.Environment(variables: variables, executablePath: executable)
        environment.realSteamRoot = scratch.sub("the-real-root")
        environment.defaultSupportDirectory = scratch.sub("default-support")
        return environment
    }

    func refusal(_ result: Result<SteamRowWatch.Prepared, SteamRowWatch.WatchRefusal>) -> String? {
        if case .failure(let refusal) = result {
            #expect(refusal.exitCode == 1)
            let object = try? JSONSerialization.jsonObject(with: Data(refusal.output.utf8)) as? [String: Any]
            return object?["detail"] as? String
        }
        return nil
    }

    @Test func theCommandLineIsCheckedAndTheTestVariablesCountOnlyForATestRoot() throws {
        let scratch = Scratch("rowwatch")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let common = ["watch", "--steam-root", steam.root.path, "--support-dir", steam.support.path]
        #expect(SteamRowWatch.isWatch(common) && SteamRowWatch.isWatch(["--steam-root", "/x", "watch"]))
        #expect(!SteamRowWatch.isWatch(["status", "watch"]) && !SteamRowWatch.isWatch(["--support-dir", "watch", "status"]))
        // In-process, `watch` is not run by the command (the program's loop runs it).
        let inProcess = SteamRowCommand.run(common, environment: environment(scratch))
        #expect(inProcess.exitCode == 1 && inProcess.output.contains("long-running"))

        // The real root from a helper that is not installed.
        var real = environment(scratch)
        real.realSteamRoot = steam.root
        #expect(refusal(SteamRowWatch.prepare(common, environment: real))?.hasPrefix("interlock") == true)
        // A test root with the application's own support folder.
        #expect(refusal(SteamRowWatch.prepare(["watch", "--steam-root", steam.root.path], environment: {
            var bare = environment(scratch)
            bare.defaultSupportDirectory = LibraryPaths.applicationSupport
            return bare
        }()))?.contains("--support-dir") == true)
        #expect(refusal(SteamRowWatch.prepare(common + ["--verbose"], environment: environment(scratch)))?.contains("unknown: --verbose") == true)
        #expect(refusal(SteamRowWatch.prepare(common, environment: environment(scratch, variables: ["DRIFTGLASS_STEAMROW_TEST_TIME_SCALE": "2"]))) != nil)
        #expect(refusal(SteamRowWatch.prepare(common, environment: environment(scratch, variables: ["DRIFTGLASS_STEAMROW_TEST_OPEN": "fake-open"]))) != nil)

        // A test root: the stand-ins count.
        let variables = ["DRIFTGLASS_STEAMROW_TEST_TIME_SCALE": "0.5", "DRIFTGLASS_STEAMROW_TEST_OPEN": "/bin/echo", "DRIFTGLASS_STEAMROW_TEST_RUNNING": "1"]
        guard case .success(let prepared) = SteamRowWatch.prepare(common + ["--bundle", "/Applications/Invented.app"], environment: environment(scratch, variables: variables)) else {
            Issue.record("refused")
            return
        }
        #expect(!prepared.realRoot && prepared.timings.poll == 1 && prepared.opener?.tool == "/bin/echo")
        #expect(prepared.opener?.bundle.path == "/Applications/Invented.app")
        #expect(prepared.clients() == [ProcessList.Entry(pid: 1, started: 0)] && prepared.gate.configuration.steamIsRunning())
        #expect(prepared.instanceLockFile == steam.support.appendingPathComponent("steamrow-watch.lock"))
        // Without a stand-in opener a test root starts no window.
        guard case .success(let quiet) = SteamRowWatch.prepare(common, environment: environment(scratch)) else {
            Issue.record("refused")
            return
        }
        #expect(quiet.opener == nil && quiet.timings == .contract)

        // The installed helper on the real root: the stand-ins do not count.
        var installed = environment(scratch, variables: variables, executable: "/Applications/Invented.app/Contents/Helpers/driftglass-steamrow")
        installed.realSteamRoot = steam.root
        guard case .success(let own) = SteamRowWatch.prepare(["watch", "--support-dir", steam.support.path], environment: installed) else {
            Issue.record("refused")
            return
        }
        #expect(own.realRoot && own.timings == .contract)
        #expect(own.opener?.tool == "/usr/bin/open" && own.opener?.bundle.path == "/Applications/Invented.app")
        #expect(own.opener?.arguments == ["-n", "-a", "/Applications/Invented.app", "--args", "--steam-row-reset"])
        #expect(own.gate.configuration.allowRealRoot)
        // (Nothing of `own` is run: it would read this machine's process table for a real client.)
    }

    /// Review of 1.1.1: a support folder inside the Steam root was accepted, and the keeper wrote
    /// its lock and log there and retried a refused patch every 60 s. Now refused at the start.
    @Test func aSupportFolderInsideASteamFolderOrTheLoginItemsIsRefusedBeforeAnythingIsWritten() throws {
        let scratch = Scratch("rowwatch")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let realRoot = scratch.sub("the-real-root")
        try FileManager.default.createDirectory(at: realRoot, withIntermediateDirectories: true)
        let before = steam.everything()
        // Inside the root given.
        let insideRoot = steam.root.appendingPathComponent("logs/dg", isDirectory: true)
        #expect(refusal(SteamRowWatch.prepare(["watch", "--steam-root", steam.root.path, "--support-dir", insideRoot.path], environment: environment(scratch)))?
            .contains("inside the Steam folder") == true)
        // The root itself.
        #expect(refusal(SteamRowWatch.prepare(["watch", "--steam-root", steam.root.path, "--support-dir", steam.root.path], environment: environment(scratch)))?
            .contains("inside the Steam folder") == true)
        // Inside the account's Steam folder, while a test root is watched.
        #expect(refusal(SteamRowWatch.prepare(["watch", "--steam-root", steam.root.path, "--support-dir", realRoot.appendingPathComponent("x").path], environment: environment(scratch)))?
            .contains("inside the Steam folder") == true)
        // A test root inside the account's Steam folder.
        #expect(refusal(SteamRowWatch.prepare(["watch", "--steam-root", realRoot.appendingPathComponent("sub").path, "--support-dir", steam.support.path], environment: environment(scratch)))?
            .contains("inside the account's Steam folder") == true)
        // Inside the folder of login items (the environment's, here a folder of the test).
        var withAgents = environment(scratch)
        withAgents.launchAgentsDirectory = scratch.sub("LaunchAgents")
        #expect(refusal(SteamRowWatch.prepare(["watch", "--steam-root", steam.root.path, "--support-dir", scratch.sub("LaunchAgents/x").path], environment: withAgents))?
            .contains("LaunchAgents") == true)
        #expect(steam.everything() == before && !exists(insideRoot) && !exists(scratch.sub("LaunchAgents")) && !exists(realRoot.appendingPathComponent("x")))

        // The program: exit 1 at once with the failure object, nothing written in the root.
        let helper = builtSteamRowHelper()
        try #require(FileManager.default.isExecutableFile(atPath: helper), "build the package first: \(helper)")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["watch", "--steam-root", steam.root.path, "--support-dir", insideRoot.path]
        process.environment = cleanEnvironment(["DRIFTGLASS_STEAMROW_TEST_RUNNING": "0", "DRIFTGLASS_STEAMROW_TEST_TIME_SCALE": "0.05"])
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { kill(process.processIdentifier, SIGKILL); process.waitUntilExit() } }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(waitUntil(seconds: 5) { !process.isRunning })
        #expect(process.terminationReason == .exit && process.terminationStatus == 1)
        #expect(output.contains("inside the Steam folder") && output.contains("failed"), "\(output)")
        #expect(steam.everything() == before && !exists(insideRoot))
    }

    @Test func theTestRunningVariableTakesAFileOfClients() throws {
        let scratch = Scratch("rowwatch")
        defer { scratch.remove() }
        let file = scratch.url.appendingPathComponent("clients")
        let clients = try #require(SteamRowCommand.testClients(file.path))
        #expect(clients() == [])
        write("0\n", to: file)
        #expect(clients() == [])
        write("4242 1800000000.5\r\n77\n", to: file)
        #expect(clients() == [ProcessList.Entry(pid: 4242, started: 1_800_000_000.5), ProcessList.Entry(pid: 77, started: 0)])
        #expect(SteamRowCommand.testClients("yes") == nil && SteamRowCommand.testClients("relative/file") == nil)
        #expect(SteamRowCommand.testClients("1")?() == [ProcessList.Entry(pid: 1, started: 0)])
        // `patch` and `status` take it as well.
        let steam = FakeRowSteam(scratch)
        var environment = SteamRowCommand.Environment(variables: ["DRIFTGLASS_STEAMROW_TEST_RUNNING": file.path], executablePath: "/tmp/build/driftglass-steamrow")
        environment.realSteamRoot = scratch.sub("the-real-root")
        let run = SteamRowCommand.run(["patch", "--steam-root", steam.root.path, "--support-dir", steam.support.path], environment: environment)
        #expect(run.exitCode == 3)
        write("0", to: file)
        #expect(SteamRowCommand.run(["patch", "--steam-root", steam.root.path, "--support-dir", steam.support.path], environment: environment).exitCode == 0)
    }

    /// The program itself on a fake root, with a stand-in client list, a recording opener and
    /// intervals 20 times shorter.
    @Test func theProgramKeepsTheRowTellsTheWindowAndEndsOnTerm() throws {
        let helper = builtSteamRowHelper()
        try #require(FileManager.default.isExecutableFile(atPath: helper), "build the package first: \(helper)")
        let scratch = Scratch("rowwatch")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let clients = scratch.url.appendingPathComponent("clients")
        let record = scratch.url.appendingPathComponent("opened")
        let opener = scratch.url.appendingPathComponent("fake-open")
        write("#!/bin/sh\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done >> '\(record.path)'\necho == >> '\(record.path)'\nexit 0\n", to: opener)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)
        write("4242 1800000000\n", to: clients)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["watch", "--steam-root", steam.root.path, "--support-dir", steam.support.path, "--bundle", "/Applications/Invented.app"]
        process.environment = cleanEnvironment([
            "DRIFTGLASS_STEAMROW_TEST_RUNNING": clients.path,
            "DRIFTGLASS_STEAMROW_TEST_OPEN": opener.path,
            "DRIFTGLASS_STEAMROW_TEST_TIME_SCALE": "0.05",
        ])
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { kill(process.processIdentifier, SIGKILL); process.waitUntilExit() } }
        func opened() -> Int { (readText(record) ?? "").components(separatedBy: "==\n").count - 1 }
        let log = steam.support.appendingPathComponent("steamrow.log")

        // A client runs and the row is reset: the window is told, once.
        #expect(waitUntil(seconds: 10) { opened() == 1 })
        #expect(readText(record) == "-n\n-a\n/Applications/Invented.app\n--args\n--steam-row-reset\n==\n")
        usleep(1_000_000)
        #expect(opened() == 1)
        #expect(!steam.gate().status().patched)
        // The client ends: patched within 2 s (0.1 s here).
        write("0\n", to: clients)
        #expect(waitUntil(seconds: 10) { steam.gate().status().patched })
        #expect(steam.backups.count == 1)
        // A new run, and Valve's newer record written while it runs: told again.
        write("4243 1800000100\n", to: clients)
        usleep(500_000)
        let synthetic = SyntheticAppInfo()
        write(Data(synthetic.file([synthetic.entry(appID: 10, change: 111, tree: synthetic.otherTree(10)),
                                   synthetic.entry(appID: 431_960, change: 40_000_002, tree: synthetic.wallpaperTree())])), to: steam.appInfoURL)
        #expect(waitUntil(seconds: 10) { opened() == 2 })
        // TERM ends it cleanly.
        kill(process.processIdentifier, SIGTERM)
        #expect(waitUntil(seconds: 5) { !process.isRunning })
        #expect(!process.isRunning && process.terminationReason == .exit && process.terminationStatus == 0)
        let lines = (readText(log) ?? "").split(separator: "\n").map { String($0.dropFirst(21)) }
        #expect(lines.first?.hasPrefix("watch: a test Steam folder") == true)
        for expected in ["keeper started, version \(LibraryBuild.text)", "client started: pid 4242", "reset found: change 40000001, client pid 4242",
                         "window told: change 40000001, onReset ask", "client ended: pid 4242", "client started: pid 4243",
                         "reset found: change 40000002, client pid 4243", "keeper ended: TERM"] {
            #expect(lines.contains(expected), "\(expected) not in \(lines)")
        }
        #expect(lines.contains { $0.hasPrefix("patch: patched, change 40000001") })
        // No token file was opened: the log names none.
        #expect(!(readText(log) ?? "").contains("config.vdf"))
    }

    @Test func theProgramEndsWithZeroWhenKeepIsOffAndWaitsForAnotherKeeper() throws {
        let helper = builtSteamRowHelper()
        try #require(FileManager.default.isExecutableFile(atPath: helper), "build the package first: \(helper)")
        let scratch = Scratch("rowwatch")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        func start() throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: helper)
            process.arguments = ["watch", "--steam-root", steam.root.path, "--support-dir", steam.support.path]
            process.environment = cleanEnvironment(["DRIFTGLASS_STEAMROW_TEST_RUNNING": "0", "DRIFTGLASS_STEAMROW_TEST_TIME_SCALE": "0.05"])
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            return process
        }
        let first = try start()
        defer { if first.isRunning { kill(first.processIdentifier, SIGKILL); first.waitUntilExit() } }
        #expect(waitUntil(seconds: 10) { steam.gate().status().patched })
        // A second keeper of the same support folder waits and ends on TERM without running.
        let second = try start()
        defer { if second.isRunning { kill(second.processIdentifier, SIGKILL); second.waitUntilExit() } }
        let log = steam.support.appendingPathComponent("steamrow.log")
        #expect(waitUntil(seconds: 5) { readText(log)?.contains("another keeper holds") == true })
        kill(second.processIdentifier, SIGTERM)
        #expect(waitUntil(seconds: 5) { !second.isRunning } && second.terminationStatus == 0)
        #expect(readText(log)?.contains("keeper ended: TERM (it never ran)") == true)
        // Keep off: a keeper that starts reads it first and ends with 0.
        try SteamRowSettings(keep: false, onReset: .ask).write(supportDirectory: steam.support)
        kill(first.processIdentifier, SIGTERM)
        #expect(waitUntil(seconds: 5) { !first.isRunning } && first.terminationStatus == 0)
        let third = try start()
        defer { if third.isRunning { kill(third.processIdentifier, SIGKILL); third.waitUntilExit() } }
        #expect(waitUntil(seconds: 5) { !third.isRunning })
        #expect(third.terminationReason == .exit && third.terminationStatus == 0)
        #expect(readText(log)?.contains("keep is off in steamrow-settings.json (at start): the keeper ends") == true)
        // A refused command line ends with 1 and prints the usual object.
        let refused = Process()
        refused.executableURL = URL(fileURLWithPath: helper)
        refused.arguments = ["watch", "--steam-root", steam.root.path, "--support-dir", steam.support.path, "--now"]
        refused.environment = cleanEnvironment()
        let pipe = Pipe()
        refused.standardOutput = pipe
        try refused.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        refused.waitUntilExit()
        #expect(refused.terminationStatus == 1 && output.contains("\"result\":\"failed\"") && output.contains("unknown: --now"))
    }
}
