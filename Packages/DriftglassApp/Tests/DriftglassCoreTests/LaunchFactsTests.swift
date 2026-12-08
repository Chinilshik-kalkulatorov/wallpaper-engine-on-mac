import Darwin
import Foundation
import Testing
@testable import DriftglassCore

@Suite struct LaunchFactsTests {
    let identity = LaunchFactsCollector.Identity(home: "/Users/alex", user: "alex")

    @Test func identityIsTakenOutOfText() {
        #expect(LaunchFactsCollector.mask("/Users/alex/Library/Application Support/Steam", identity: identity)
            == "~/Library/Application Support/Steam")
        #expect(LaunchFactsCollector.mask("/Users/alexandra/x and /Users/alex", identity: identity) == "/Users/alexandra/x and ~")
        let moved = LaunchFactsCollector.Identity(home: "/Volumes/Home/alex", user: "alex")
        #expect(LaunchFactsCollector.mask("/Users/alex/a /Volumes/Home/alex/b", identity: moved) == "/Users/<user>/a ~/b")
        #expect(LaunchFactsCollector.mask("id 76561198012345678 end", identity: identity) == "id <steamid64> end")
        #expect(LaunchFactsCollector.mask("765611980123456789", identity: identity) == "765611980123456789")
        #expect(LaunchFactsCollector.mask("~/Steam/userdata/123456789/config", identity: identity) == "~/Steam/userdata/<account>/config")
        #expect(LaunchFactsCollector.mask("line one\nline two\u{1B}[0m", identity: identity) == "line one line two [0m")
        // The bare name as a word of its own goes too; as part of another word it stays.
        #expect(LaunchFactsCollector.mask("/tmp/-Users-alex-Notion/alex.log by alexander", identity: identity)
            == "/tmp/-Users-<user>-Notion/<user>.log by alexander")
        let common = LaunchFactsCollector.Identity(home: "/Users/steam", user: "steam")
        #expect(LaunchFactsCollector.mask("/Users/steam/x steam_osx Steam.AppBundle steam", identity: common) == "~/x steam_osx Steam.AppBundle steam")
        // Case does not matter: the file system and Steam account names ignore it.
        let capital = LaunchFactsCollector.Identity(home: "/Users/Alice", user: "Alice")
        #expect(LaunchFactsCollector.mask("/users/alice/x /USERS/ALICE/y alice ALICE", identity: capital)
            == "~/x ~/y <user> <user>")
        // An empty identity masks nothing by accident.
        let nobody = LaunchFactsCollector.Identity(home: "/", user: "")
        #expect(LaunchFactsCollector.mask("/Users/x/file", identity: nobody) == "/Users/x/file")
    }

    @Test func aStartFromSteamIsRecognisedAndAccountValuesAreMasked() {
        let environment = [
            "SteamAppUser": "alex_the_gamer",
            "SteamUser": "alex_the_gamer",
            "STEAMID": "76561198012345678",
            "SteamGameId": "12345678901234567890",
            "SteamClientLaunch": "1",
            "SteamAppId": "0",
            "STEAM_COMPAT_CLIENT_INSTALL_PATH": "/Users/alex/Library/Application Support/Steam",
            "DYLD_INSERT_LIBRARIES": "/Users/alex/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/gameoverlayrenderer.dylib",
            "STEAM_AUTH_TOKEN": "secret-value",
            "HOME": "/Users/alex",
            "PATH": "/usr/bin",
            "TERM_SESSION_ID": "Applications",
            "__CFBundleIdentifier": "com.valvesoftware.steam",
            "__CF_USER_TEXT_ENCODING": "0x1F6:0x7:0x31",
            "XPC_SERVICE_NAME": "application.local.driftglass.app.1.2",
        ]
        let facts = LaunchFactsCollector.make(
            arguments: ["/Users/alex/Applications/Driftglass.app/Contents/MacOS/Driftglass", "--from", "/Users/alex/x"],
            workingDirectory: "/Users/alex/Applications",
            environment: environment,
            ancestors: [ProcessEntry(pid: 500, path: "/Users/alex/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"),
                        ProcessEntry(pid: 1, path: "/sbin/launchd")],
            parentArguments: ["steam_osx", "-userdata", "/Users/alex/Library/Application Support/Steam/userdata/4242",
                              "-login", "alex_the_gamer", "--token=secret-value"],
            images: ["/usr/lib/libSystem.B.dylib",
                     "/Users/alex/Applications/Driftglass.app/Contents/MacOS/Driftglass",
                     "/Users/alex/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/gameoverlayrenderer.dylib"],
            identity: identity)
        #expect(facts.launchedFromSteam)
        #expect(facts.executable == "~/Applications/Driftglass.app/Contents/MacOS/Driftglass")
        #expect(facts.arguments == ["--from", "~/x"])
        #expect(facts.workingDirectory == "~/Applications")
        #expect(facts.ancestors.first?.path == "~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx")
        #expect(facts.parentArguments == ["steam_osx", "-userdata", "~/Library/Application Support/Steam/userdata/<account>",
                                          "-login", Text.hiddenValue, "--token=\(Text.hiddenValue)"])
        #expect(facts.injectedLibraries == ["~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/gameoverlayrenderer.dylib"])

        let values = Dictionary(uniqueKeysWithValues: facts.environment.map { ($0.name, $0.value) })
        #expect(values["SteamAppUser"] == Text.maskedValue(14))
        #expect(values["SteamUser"] == Text.maskedValue(14))
        #expect(values["STEAMID"] == Text.maskedValue(17))
        #expect(values["STEAM_AUTH_TOKEN"] == Text.maskedValue(12))
        #expect(values["SteamGameId"] == "12345678901234567890")
        #expect(values["SteamClientLaunch"] == "1")
        #expect(values["STEAM_COMPAT_CLIENT_INSTALL_PATH"] == "~/Library/Application Support/Steam")
        #expect(values["__CFBundleIdentifier"] == "com.valvesoftware.steam")
        #expect(values["XPC_SERVICE_NAME"] == "application.local.driftglass.app.1.2")
        #expect(values["HOME"] == nil && values["PATH"] == nil && values["TERM_SESSION_ID"] == nil)
        #expect(values["__CF_USER_TEXT_ENCODING"] == nil)
        #expect(facts.environment.map(\.name) == facts.environment.map(\.name).sorted())

        // Nothing that names the account or the user survives in what is written.
        let written = facts.lines().joined(separator: "\n")
        #expect(!written.contains("alex"))
        #expect(!written.contains("76561198012345678"))
        #expect(!written.contains("4242"))
        #expect(!written.contains("secret-value"))
        #expect(!written.contains("the_gamer"))
        #expect(written.contains(Text.factFromSteam(true)))
    }

    @Test func accountValuesAndTheUserNameAreMaskedWhateverTheirCase() {
        let capital = LaunchFactsCollector.Identity(home: "/Users/Alice", user: "Alice")
        let facts = LaunchFactsCollector.make(
            arguments: ["/Applications/Driftglass.app/Contents/MacOS/Driftglass"], workingDirectory: "/users/alice",
            environment: ["SteamAppUser": "alice_acc", "SteamClientLaunch": "1", "SteamPath": "/USERS/alice/Steam ALICE_ACC"],
            ancestors: [ProcessEntry(pid: 500, path: "/Users/ALICE/Steam/steam_osx")],
            parentArguments: ["steam_osx", "--account=Alice_Acc", "alice", "ALICE_ACC"],
            images: [], identity: capital)
        #expect(facts.parentArguments == ["steam_osx", "--account=\(Text.hiddenValue)", "<user>", Text.hiddenValue])
        #expect(facts.workingDirectory == "~")
        #expect(facts.ancestors.first?.path == "~/Steam/steam_osx")
        let written = facts.lines().joined(separator: "\n")
        #expect(written.range(of: "alice", options: .caseInsensitive) == nil)
        #expect(written.contains("SteamPath = ~/Steam \(Text.hiddenValue)"))
    }

    @Test func aStartFromFinderIsNotTakenForSteam() {
        let facts = LaunchFactsCollector.make(
            arguments: ["/Applications/Driftglass.app/Contents/MacOS/Driftglass"], workingDirectory: "/",
            environment: ["XPC_SERVICE_NAME": "application.local.driftglass.app.9", "PATH": "/usr/bin"],
            ancestors: [ProcessEntry(pid: 1, path: "/sbin/launchd")], parentArguments: [],
            images: ["/usr/lib/libobjc.A.dylib", "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"],
            identity: identity)
        #expect(!facts.launchedFromSteam)
        #expect(facts.injectedLibraries.isEmpty)
        let lines = facts.lines()
        #expect(lines.contains(Text.factFromSteam(false)))
        #expect(lines.contains(Text.factArguments([])))
        #expect(lines.contains(Text.factLibrariesHeader(0)))
        #expect(lines.contains(Text.factAncestor(level: 0, pid: 1, path: "/sbin/launchd")))
    }

    @Test func aLongParentCommandLineIsCut() {
        let facts = LaunchFactsCollector.make(arguments: ["/a"], workingDirectory: "/", environment: [:], ancestors: [],
                                              parentArguments: [String(repeating: "x", count: 5000)] + (0..<100).map { "arg\($0)" },
                                              images: [], identity: identity)
        #expect(facts.parentArguments.count == 24)
        #expect(facts.parentArguments[0].count == 300)
        #expect(facts.parentArguments[1] == "arg0")
    }

    @Test func theOwnExecutableIsNeverAnInjectedLibrary() {
        // A build folder whose path contains "steam" must not make the application its own overlay.
        let executable = "/Users/alex/steam-tools/Driftglass"
        let facts = LaunchFactsCollector.make(arguments: [executable], workingDirectory: "/", environment: [:], ancestors: [],
                                              parentArguments: [], images: [executable, "/usr/lib/dyld"], identity: identity)
        #expect(facts.injectedLibraries.isEmpty)
        #expect(!facts.launchedFromSteam)
        #expect(facts.lines().contains(Text.factParentUnknown))
    }

    @Test func theFactsOfThisProcessCanBeRead() throws {
        let own = getpid()
        #expect(ProcessInspector.parent(of: own) == getppid())
        let path = try #require(ProcessInspector.executablePath(of: own))
        #expect(path.hasPrefix("/"))
        let arguments = try #require(ProcessInspector.arguments(of: own))
        #expect(arguments.count == CommandLine.arguments.count)
        #expect(arguments.first == CommandLine.arguments.first)
        #expect(ProcessInspector.parent(of: -5) == nil)
        #expect(ProcessInspector.executablePath(of: 0x3FFF_FFF0) == nil)

        let facts = LaunchFactsCollector.collect()
        #expect(facts.ancestors.first?.pid == getppid())
        #expect(facts.ancestors.last?.pid == 1 || facts.ancestors.count == 24)
        #expect(!facts.lines().joined(separator: "\n").contains(NSHomeDirectory()))
    }
}

@Suite struct LaunchLogTests {
    @Test func linesAreStampedKeptOnOneLineAndAppended() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let log = LaunchLog(url: sandbox.root.appendingPathComponent("launch.log"))
        #expect(log.tail() == "")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = log.append(["one", "two\nforged line"], date: date)
        log.append(["three"], date: date)
        #expect(first.count == 2)
        let lines = log.tail().split(separator: "\n").map(String.init)
        #expect(lines.count == 3)
        #expect(lines[0].hasSuffix("] [pid \(getpid())] one"))
        #expect(lines[1].hasSuffix("] [pid \(getpid())] two forged line"))
        #expect(lines[0].hasPrefix("[20"))
        #expect(LaunchLog.format("x", date: date, pid: 7).hasSuffix(".000] [pid 7] x"))
        let mode = try #require(try FileManager.default.attributesOfItem(atPath: log.url.path)[.posixPermissions] as? NSNumber)
        #expect(mode.intValue == 0o600)
    }

    @Test func theLogRotatesOnceAtOneMebibyte() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let log = LaunchLog(url: sandbox.root.appendingPathComponent("launch.log"))
        let block = String(repeating: "x", count: 1900)
        for _ in 0..<600 { log.append([block]) }
        let size = try #require(try FileManager.default.attributesOfItem(atPath: log.url.path)[.size] as? NSNumber)
        #expect(size.intValue <= LaunchLog.maximumBytes)
        #expect(FileManager.default.fileExists(atPath: log.url.path + ".1"))
        let tail = log.tail(maximumBytes: 5000)
        #expect(tail.utf8.count <= 5000)
        #expect(tail.hasPrefix("["))
    }
}
