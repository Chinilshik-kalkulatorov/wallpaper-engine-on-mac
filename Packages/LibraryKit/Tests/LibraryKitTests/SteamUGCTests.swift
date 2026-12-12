import Darwin
import Foundation
import Testing
@testable import LibraryKit

// The subscribe helper (1.1.0, rule 1). Every session runs against `FakeSteamUGC`, scripted and in
// memory; no test loads the Steam client's library, starts Steam or touches the network. One test
// compiles a stand-in library of its own with clang and loads that, to prove the C bindings.

/// A scripted Steam: records every call.
final class FakeSteamUGC: SteamUGCLibrary {
    var initResult: Int32 = 0
    var initMessage = ""
    var interfaces = true
    /// The call handle SubscribeItem / UnsubscribeItem return.
    var handle: UInt64 = 77
    /// After how many looks the call completes; nil: never.
    var completesAfter: Int? = 2
    var ioFailed = false
    /// The bytes GetAPICallResult writes; nil: it fails.
    var resultBytes: [UInt8]? = nil
    var states: [UInt64: UInt32] = [:]
    /// The states one item goes through on successive looks (then the last one stays).
    var stateSequence: [UInt64: [UInt32]] = [:]
    var download: (UInt64, UInt64)? = nil
    var subscribedCount: UInt32 = 716
    private(set) var calls: [String] = []
    private var looks = 0

    func record(_ call: String) { calls.append(call) }

    func initialise() -> (Int32, String) {
        record("init")
        return (initResult, initMessage)
    }

    var interfacesPresent: Bool { interfaces }

    func subscribe(_ id: UInt64) -> UInt64 {
        record("subscribe \(id)")
        return handle
    }

    func unsubscribe(_ id: UInt64) -> UInt64 {
        record("unsubscribe \(id)")
        return handle
    }

    func callCompleted(_ call: UInt64) -> (done: Bool, ioFailed: Bool) {
        looks += 1
        guard let completesAfter, looks >= completesAfter else { return (false, false) }
        return (true, ioFailed)
    }

    func callResult(_ call: UInt64, expected: Int32) -> [UInt8]? {
        record("result \(expected)")
        return resultBytes
    }

    func callFailureReason(_ call: UInt64) -> Int32 { 3 }

    func numSubscribed() -> UInt32 {
        record("count")
        return subscribedCount
    }

    func itemState(_ id: UInt64) -> UInt32 {
        if var sequence = stateSequence[id], !sequence.isEmpty {
            let next = sequence.removeFirst()
            if !sequence.isEmpty { stateSequence[id] = sequence } else { stateSequence[id] = nil; states[id] = next }
            return next
        }
        return states[id] ?? 0
    }

    func downloadInfo(_ id: UInt64) -> (UInt64, UInt64)? { download }
    func runCallbacks() { record("callbacks") }
    func shutdown() { record("shutdown") }

    var shutdowns: Int { calls.filter { $0 == "shutdown" }.count }
    var changes: [String] { calls.filter { $0.hasPrefix("subscribe") || $0.hasPrefix("unsubscribe") } }
}

/// The 12 bytes of a subscribe or unsubscribe result: Int32 eResult, then UInt64 id, packed by 4.
func callResultBytes(eresult: Int32, id: UInt64) -> [UInt8] {
    var bytes: [UInt8] = []
    withUnsafeBytes(of: eresult.littleEndian) { bytes.append(contentsOf: $0) }
    withUnsafeBytes(of: id.littleEndian) { bytes.append(contentsOf: $0) }
    return bytes
}

/// A clock that moves only when the session sleeps.
final class SessionClock: @unchecked Sendable {
    private let lock = NSLock()
    private var moment = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { moment } }
    func advance(_ seconds: Double) { lock.withLock { moment = moment.addingTimeInterval(seconds) } }
}

struct UGCHarness {
    let fake = FakeSteamUGC()
    let clock = SessionClock()
    var running = true
    var tableReadable = true
    var libraryPath = "/invented/stand-in/libsteam_api.dylib"
    var executable = "/invented/build/driftglass-steamugc"
    var variables: [String: String] = [:]
    var inputOpenFor = Int.max

    func environment(made: LibraryMade = LibraryMade()) -> SteamUGCCommand.Environment {
        var environment = SteamUGCCommand.Environment(variables: variables, executablePath: executable)
        environment.realLibraryPath = "/invented/steam/libsteam_api.dylib"
        environment.libraryPath = libraryPath
        let running = self.running, readable = self.tableReadable
        environment.processNames = { readable ? (running ? ["launchd", "steam_osx", "Finder"] : ["launchd", "Finder"]) : nil }
        let fake = self.fake
        environment.makeLibrary = { path in
            made.paths.append(path)
            return .success(fake)
        }
        var session = SteamUGCSession()
        let clock = self.clock
        session.now = { clock.now }
        session.sleep = { clock.advance($0) }
        var left = inputOpenFor
        session.inputIsOpen = {
            left -= 1
            return left >= 0
        }
        environment.session = session
        return environment
    }

    func run(_ arguments: [String], made: LibraryMade = LibraryMade()) -> (code: Int32, lines: [SteamUGCResult], text: [String]) {
        var text: [String] = []
        let code = SteamUGCCommand.run(arguments, environment: environment(made: made)) { text.append($0) }
        let lines = text.compactMap { try? JSONDecoder().decode(SteamUGCResult.self, from: Data($0.utf8)) }
        return (code, lines, text)
    }
}

final class LibraryMade: @unchecked Sendable {
    var paths: [String] = []
}

@Suite struct SteamUGCSessionTests {
    @Test func aSubscribeThatSteamAcceptsIsOkAndShutsTheSessionDownOnce() throws {
        let harness = UGCHarness()
        harness.fake.resultBytes = callResultBytes(eresult: 1, id: 3_900_000_101)
        harness.fake.states[3_900_000_101] = 0x21
        harness.fake.download = (0, 52_000_000)
        let run = harness.run(["subscribe", "3900000101", "--json"])
        #expect(run.code == 0)
        let line = try #require(run.lines.first)
        #expect(line.result == .ok && line.eresult == 1 && line.id == "3900000101")
        #expect(line.state == SteamUGCItemState(raw: 0x21) && line.state?.subscribed == true && line.state?.pending == true && line.state?.installed == false)
        #expect(line.bytesDownloaded == 0 && line.bytesTotal == 52_000_000 && line.initMs != nil)
        #expect(harness.fake.calls.first == "init" && harness.fake.calls.last == "shutdown" && harness.fake.shutdowns == 1)
        #expect(harness.fake.calls.contains("result 1313") && harness.fake.changes == ["subscribe 3900000101"])
        // Every name of the contract's shape is written, a missing value as null.
        let object = try #require(try JSONSerialization.jsonObject(with: Data(run.text[0].utf8)) as? [String: Any])
        #expect(Set(object.keys) == ["result", "eresult", "id", "state", "bytesDownloaded", "bytesTotal", "count", "initMs", "detail"])
        #expect(object["count"] is NSNull && object["detail"] is NSNull)
        let state = try #require(object["state"] as? [String: Any])
        #expect(Set(state.keys) == ["subscribed", "legacy", "installed", "needsUpdate", "downloading", "pending", "raw"] && state["raw"] as? Int == 0x21)
    }

    @Test func unsubscribeAsksForItsOwnCallback() throws {
        let harness = UGCHarness()
        harness.fake.resultBytes = callResultBytes(eresult: 1, id: 3_900_000_101)
        let run = harness.run(["unsubscribe", "3900000101"])
        #expect(run.code == 0 && run.lines.first?.result == .ok)
        #expect(harness.fake.calls.contains("result 1315") && harness.fake.changes == ["unsubscribe 3900000101"])
    }

    @Test func accessDeniedAndOtherResultsFail() throws {
        for (eresult, words) in [(Int32(15), "Steam отказал в доступе к этому файлу"), (Int32(2), "Steam не выполнил запрос (код 2)")] {
            let harness = UGCHarness()
            harness.fake.resultBytes = callResultBytes(eresult: eresult, id: 3_900_000_101)
            let run = harness.run(["subscribe", "3900000101", "--json"])
            #expect(run.code == 1)
            let line = try #require(run.lines.first)
            #expect(line.result == .failed && line.eresult == Int(eresult) && line.russianText == words && !line.fallsBackToSteamPage)
            #expect(harness.fake.shutdowns == 1)
        }
    }

    @Test func aCallHandleOfZeroAFailedCallAndAWrongBufferFail() throws {
        let zero = UGCHarness()
        zero.fake.handle = 0
        let none = zero.run(["subscribe", "3900000101"])
        #expect(none.code == 1 && none.lines.first?.result == .failed && none.lines.first?.detail?.contains("could not be called") == true)
        #expect(!zero.fake.calls.contains { $0.hasPrefix("result") } && zero.fake.shutdowns == 1)

        let io = UGCHarness()
        io.fake.ioFailed = true
        io.fake.resultBytes = callResultBytes(eresult: 1, id: 3_900_000_101)
        #expect(io.run(["subscribe", "3900000101"]).lines.first?.detail?.contains("ESteamAPICallFailure 3") == true)

        let unread = UGCHarness()
        unread.fake.resultBytes = nil
        #expect(unread.run(["subscribe", "3900000101"]).lines.first?.result == .failed)

        for size in [11, 16, 0] {
            let wrong = UGCHarness()
            wrong.fake.resultBytes = Array(callResultBytes(eresult: 1, id: 3_900_000_101).prefix(size)) + (size > 12 ? [0, 0, 0, 0] : [])
            let run = wrong.run(["subscribe", "3900000101"])
            #expect(run.code == 1 && run.lines.first?.result == .failed && run.lines.first?.detail?.contains("not 12") == true, "size \(size)")
        }

        let other = UGCHarness()
        other.fake.resultBytes = callResultBytes(eresult: 1, id: 3_900_000_999)
        #expect(other.run(["subscribe", "3900000101"]).lines.first?.detail?.contains("another file") == true)
    }

    @Test func aCallThatNeverCompletesTimesOutAfterTwentySecondsAndShutsDownOnce() throws {
        let harness = UGCHarness()
        harness.fake.completesAfter = nil
        let started = harness.clock.now
        let run = harness.run(["subscribe", "3900000101", "--json"])
        #expect(run.code == 6 && run.lines.first?.result == .timeout)
        let waited = harness.clock.now.timeIntervalSince(started)
        #expect(waited >= 20 && waited < 20.2, "\(waited)")
        #expect(harness.fake.shutdowns == 1)
        // Callbacks are pumped while it waits: every 50 ms.
        #expect(harness.fake.calls.filter { $0 == "callbacks" }.count >= 400)
    }

    @Test func initFailuresSayWhyAndNeverShutDown() throws {
        for (code, meaning) in [(Int32(1), "failed"), (Int32(2), "no Steam client is running"), (Int32(3), "another version")] {
            let harness = UGCHarness()
            harness.fake.initResult = code
            harness.fake.initMessage = "Invented message \(code)"
            let run = harness.run(["subscribe", "3900000101", "--json"])
            #expect(run.code == 5)
            let line = try #require(run.lines.first)
            #expect(line.result == .initFailed && line.detail?.contains(meaning) == true && line.detail?.contains("Invented message \(code)") == true)
            #expect(line.fallsBackToSteamPage)
            #expect(harness.fake.calls == ["init"])
        }
        let missing = UGCHarness()
        missing.fake.interfaces = false
        let run = missing.run(["state", "3900000101"])
        #expect(run.code == 4 && run.lines.first?.result == .interfaceMissing && missing.fake.calls == ["init", "shutdown"])
    }

    @Test func stateAndCountNeverSubscribeOrUnsubscribe() throws {
        let harness = UGCHarness()
        harness.fake.states = [3_900_000_101: 0x5, 3_900_000_102: 0x11]
        harness.fake.download = (1_000, 4_000)
        let run = harness.run(["state", "3900000101", "3900000102", "3900000101", "--json"])
        #expect(run.code == 0 && run.lines.map(\.id) == ["3900000101", "3900000102"])
        #expect(run.lines[0].state?.isSettled == true && run.lines[1].state?.downloading == true && run.lines[1].state?.installed == false)
        let count = harness.run(["count"])
        #expect(count.code == 0 && count.lines.first?.count == 716 && count.lines.first?.id == nil)
        let subscribed = harness.run(["subscribed", "--json"])
        #expect(subscribed.lines.first?.count == 716)
        let named = harness.run(["subscribed", "3900000102"])
        #expect(named.lines.first?.state?.subscribed == true)
        #expect(harness.fake.changes.isEmpty && !harness.fake.calls.contains { $0.hasPrefix("result") })
        #expect(harness.fake.shutdowns == 4)
    }

    @Test func theStateBits() {
        let all = SteamUGCItemState(raw: 0x3F)
        #expect(all.subscribed && all.legacy && all.installed && all.needsUpdate && all.downloading && all.pending && all.raw == 63)
        let installed = SteamUGCItemState(raw: 0x5)
        #expect(installed.subscribed && installed.installed && !installed.legacy && !installed.downloading && installed.isSettled)
        #expect(!SteamUGCItemState(raw: 0x5 | 0x10).isSettled && !SteamUGCItemState(raw: 0x5 | 0x20).isSettled && !SteamUGCItemState(raw: 0x1).isSettled)
    }

    @Test func followReportsEveryHalfSecondUntilTheItemIsInstalled() throws {
        let harness = UGCHarness()
        harness.fake.resultBytes = callResultBytes(eresult: 1, id: 3_900_000_101)
        // After the subscribe answer: pending, downloading twice, then installed.
        harness.fake.stateSequence[3_900_000_101] = [0x21, 0x21, 0x11, 0x11, 0x5]
        let run = harness.run(["subscribe", "3900000101", "--follow", "3900000101", "--json"])
        #expect(run.code == 0)
        #expect(run.lines.map { $0.state?.raw ?? -1 } == [0x21, 0x21, 0x11, 0x11, 0x5])
        #expect(run.lines.last?.state?.isSettled == true && harness.fake.shutdowns == 1)

        // Standard input closing ends it too.
        var closing = UGCHarness()
        closing.inputOpenFor = 2
        closing.fake.states[3_900_000_101] = 0x21
        let stopped = closing.run(["state", "3900000101", "--follow", "3900000101"])
        #expect(stopped.lines.count == 3 && closing.fake.shutdowns == 1)
    }

    @Test func badCommandLinesAreRefusedBeforeAnythingRuns() throws {
        let harness = UGCHarness()
        for arguments in [[], ["subscribe"], ["subscribe", "0"], ["subscribe", "12a"], ["state", "123456789012345678901"], ["subscribe", "18446744073709551616"],
                          ["count", "1"], ["subscribe", "1", "unsubscribe", "2"], ["--follow"], ["state", "1", "--follow", "x"], ["format", "1"]] {
            let made = LibraryMade()
            let run = harness.run(arguments, made: made)
            #expect(run.code == 1 && run.lines.first?.result == .failed && run.lines.first?.detail?.hasPrefix("usage") == true, "\(arguments)")
            #expect(made.paths.isEmpty)
        }
        #expect(harness.fake.calls.isEmpty)
        // The largest id that fits 64 bits is taken.
        #expect(SteamUGC.parseID("18446744073709551615") == UInt64.max && SteamUGC.parseID("00") == nil)
        var version = ""
        #expect(SteamUGCCommand.run(["--version"], environment: harness.environment()) { version = $0 } == 0)
        #expect(version == "driftglass-steamugc \(LibraryBuild.text)")
    }
}

@Suite struct SteamUGCGateTests {
    @Test func withoutARunningClientNothingIsLoaded() throws {
        var harness = UGCHarness()
        harness.running = false
        let made = LibraryMade()
        let run = harness.run(["subscribe", "3900000101", "--json"], made: made)
        #expect(run.code == 3 && run.lines.first?.result == .steamNotRunning && run.lines.first?.fallsBackToSteamPage == true)
        #expect(made.paths.isEmpty && harness.fake.calls.isEmpty)
        // An unreadable process table counts as no client: nothing is loaded either.
        harness.running = true
        harness.tableReadable = false
        let unknown = harness.run(["count"], made: made)
        #expect(unknown.code == 3 && made.paths.isEmpty)
    }

    @Test func theRealLibraryIsLoadedOnlyByTheInstalledHelper() throws {
        var harness = UGCHarness()
        harness.libraryPath = "/invented/steam/libsteam_api.dylib"
        let made = LibraryMade()
        let refused = harness.run(["count"], made: made)
        #expect(refused.code == 1 && refused.lines.first?.result == .notAllowed && made.paths.isEmpty)
        #expect(refused.lines.first?.fallsBackToSteamPage == true)
        // A build folder is not an installed bundle, nor is a bundle outside /Applications.
        harness.executable = "/Users/invented/Applications/Driftglass.app/Contents/Helpers/driftglass-steamugc"
        #expect(harness.run(["count"], made: made).lines.first?.result == .notAllowed)
        harness.executable = "/Applications/Driftglass.app/Contents/Helpers/driftglass-steamugc"
        #expect(harness.run(["count"], made: made).code == 0 && made.paths == ["/invented/steam/libsteam_api.dylib"])
        harness.executable = "/invented/build/driftglass-steamugc"
        harness.variables[SteamUGC.allowRealVariable] = "1"
        #expect(harness.run(["count"], made: made).code == 0 && made.paths.count == 2)
    }

    @Test func theSymbolListIsTheContractsAndTheLibraryLivesInTheClientsHelper() {
        #expect(SteamUGC.symbolNames == [
            "SteamAPI_InitFlat", "SteamAPI_Shutdown", "SteamAPI_RunCallbacks", "SteamAPI_SteamUGC_v021", "SteamAPI_SteamUtils_v011",
            "SteamAPI_ISteamUGC_SubscribeItem", "SteamAPI_ISteamUGC_UnsubscribeItem", "SteamAPI_ISteamUGC_GetNumSubscribedItems",
            "SteamAPI_ISteamUGC_GetItemState", "SteamAPI_ISteamUGC_GetItemDownloadInfo", "SteamAPI_ISteamUtils_IsAPICallCompleted",
            "SteamAPI_ISteamUtils_GetAPICallResult", "SteamAPI_ISteamUtils_GetAPICallFailureReason",
        ])
        #expect(SteamUGC.libraryPath(steamRoot: URL(fileURLWithPath: "/invented/Steam")) == "/invented/Steam/Steam.AppBundle/Steam/Contents/MacOS/Frameworks/Steam Helper.app/Contents/MacOS/libsteam_api.dylib")
        #expect(SteamUGC.valveRequirement == "anchor apple generic and certificate leaf[subject.OU] = \"MXGJJ98X76\"")
        #expect(SteamUGC.subscribeCallback == 1313 && SteamUGC.unsubscribeCallback == 1315 && SteamUGC.callResultSize == 12)
        #expect(SteamUGC.parseCallResult(callResultBytes(eresult: 15, id: 42))! == (15, 42))
    }

    @Test func theNoOtherFileOfTheSteamFolderIsNamed() throws {
        // The helper reads no Steam config, token or cookie file: none of their names is in its sources.
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        for name in ["LibraryKit/SteamUGC.swift", "LibraryKit/SteamUGCClient.swift", "driftglass-steamugc/main.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            for forbidden in ["config.vdf", "local.vdf", "localconfig", "loginusers", "licensecache", "htmlcache", "connection_log", "RestartAppIfNecessary("] {
                #expect(!text.contains(forbidden), "\(name) names \(forbidden)")
            }
        }
    }

    struct LoaderStage {
        let scratch = Scratch("ugc")
        var file: URL { scratch.url.appendingPathComponent("libsteam_api.dylib") }

        init() {
            write("not a library, a stand-in", to: file)
        }

        func loader(signature: String? = nil, opened: OpenLog) -> SteamUGCLoader {
            var loader = SteamUGCLoader(path: file.path)
            loader.checkSignature = { _, _ in signature }
            loader.open = { path in
                opened.events.append("open \(path)")
                return .failure("stand-in")
            }
            loader.setVariable = { name, value in opened.events.append("set \(name)=\(value)") }
            return loader
        }
    }

    final class OpenLog: @unchecked Sendable {
        var events: [String] = []
    }

    @Test func aMissingALinkedAndAFolderLibraryAreNotLoaded() throws {
        let stage = LoaderStage()
        defer { stage.scratch.remove() }
        let log = OpenLog()
        var loader = stage.loader(opened: log)
        loader.path = stage.scratch.url.appendingPathComponent("absent.dylib").path
        guard case .failure(let missing) = loader.load() else { Issue.record("a missing file loads"); return }
        #expect(missing.result == .libraryMissing && missing.exitCode == 4)

        let link = stage.scratch.url.appendingPathComponent("linked.dylib")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: stage.file)
        loader.path = link.path
        guard case .failure(let linked) = loader.load() else { Issue.record("a link loads"); return }
        #expect(linked.result == .libraryUntrusted && linked.detail?.contains("symbolic link") == true)

        loader.path = stage.scratch.url.path
        guard case .failure(let folder) = loader.load() else { Issue.record("a folder loads"); return }
        #expect(folder.result == .libraryUntrusted)
        #expect(log.events.isEmpty)
    }

    @Test func aLibraryThatFailsTheSignatureCheckIsNeverOpened() throws {
        let stage = LoaderStage()
        defer { stage.scratch.remove() }
        let log = OpenLog()
        guard case .failure(let untrusted) = stage.loader(signature: "the signature does not satisfy", opened: log).load() else {
            Issue.record("an unsigned stand-in loads")
            return
        }
        #expect(untrusted.result == .libraryUntrusted && untrusted.exitCode == 4 && untrusted.fallsBackToSteamPage)
        #expect(log.events.isEmpty)
        // Signed: the variables are set before the library is opened.
        guard case .failure(let unopened) = stage.loader(opened: log).load() else { Issue.record("the stand-in opens"); return }
        #expect(unopened.result == .libraryMissing && log.events == ["set SteamAppId=431960", "set SteamGameId=431960", "open \(stage.file.path)"])
    }

    @Test func aLibraryWithoutOneNameIsInterfaceMissing() throws {
        let stage = LoaderStage()
        defer { stage.scratch.remove() }
        var loader = stage.loader(opened: OpenLog())
        loader.open = { _ in .success(UnsafeMutableRawPointer(bitPattern: 0x1000)!) }
        loader.lookup = { _, name in name == "SteamAPI_ISteamUGC_GetItemDownloadInfo" ? nil : UnsafeMutableRawPointer(bitPattern: 0x2000) }
        guard case .failure(let missing) = loader.load() else { Issue.record("a library without a name loads"); return }
        #expect(missing.result == .interfaceMissing && missing.detail == "libsteam_api.dylib has no SteamAPI_ISteamUGC_GetItemDownloadInfo")
    }

    @Test func theSignatureCheckIsSecuritysOwn() {
        // An Apple program satisfies Apple's anchor and not Valve's Developer ID.
        #expect(SteamUGC.signatureProblem(path: "/bin/ls", requirement: "anchor apple") == nil)
        let problem = SteamUGC.signatureProblem(path: "/bin/ls", requirement: SteamUGC.valveRequirement)
        #expect(problem?.contains("does not satisfy") == true)
        // A file without a signature has none to satisfy.
        let scratch = Scratch("ugc-sig")
        defer { scratch.remove() }
        write("plain text", to: scratch.url.appendingPathComponent("plain.dylib"))
        #expect(SteamUGC.signatureProblem(path: scratch.url.appendingPathComponent("plain.dylib").path, requirement: SteamUGC.valveRequirement) != nil)
    }

    /// A stand-in library of our own, compiled here, loaded through the real `dlopen` and `dlsym`
    /// and called through the C function types: the bindings, not Steam, are what is proven.
    @Test func theBindingsCallAStandInLibraryCompiledHere() throws {
        let clang = "/usr/bin/clang"
        guard FileManager.default.isExecutableFile(atPath: clang) else {
            Issue.record("no clang on this Mac")
            return
        }
        let scratch = Scratch("ugc-dylib")
        defer { scratch.remove() }
        let source = scratch.url.appendingPathComponent("standin.c")
        write("""
            #include <stdint.h>
            #include <stdbool.h>
            #include <string.h>
            static int ugc, utils, pumped, shut;
            static uint64_t last;
            int SteamAPI_InitFlat(char *message) { strcpy(message, "stand-in ready"); return 0; }
            void SteamAPI_Shutdown(void) { shut++; }
            void SteamAPI_RunCallbacks(void) { pumped++; }
            void *SteamAPI_SteamUGC_v021(void) { return &ugc; }
            void *SteamAPI_SteamUtils_v011(void) { return &utils; }
            uint64_t SteamAPI_ISteamUGC_SubscribeItem(void *self, uint64_t id) { if (self != &ugc) return 0; last = id; return 0x1234567890ULL; }
            uint64_t SteamAPI_ISteamUGC_UnsubscribeItem(void *self, uint64_t id) { if (self != &ugc) return 0; last = id; return 0x1234567891ULL; }
            uint32_t SteamAPI_ISteamUGC_GetNumSubscribedItems(void *self, bool disabled) { return disabled ? 9 : 7; }
            uint32_t SteamAPI_ISteamUGC_GetItemState(void *self, uint64_t id) { return id == last ? 0x5 : 0x0; }
            bool SteamAPI_ISteamUGC_GetItemDownloadInfo(void *self, uint64_t id, uint64_t *done, uint64_t *total) {
                if (id != last) return false; *done = 3000000000ULL; *total = 4000000000ULL; return true; }
            bool SteamAPI_ISteamUtils_IsAPICallCompleted(void *self, uint64_t call, bool *failed) {
                *failed = false; return self == &utils && (call == 0x1234567890ULL || call == 0x1234567891ULL) && pumped >= 2; }
            bool SteamAPI_ISteamUtils_GetAPICallResult(void *self, uint64_t call, void *buffer, int size, int expected, bool *failed) {
                if (size != 12 || expected != (call == 0x1234567890ULL ? 1313 : 1315)) { *failed = true; return false; }
                int32_t result = 1; memcpy(buffer, &result, 4); memcpy((char *)buffer + 4, &last, 8); *failed = false; return true; }
            int SteamAPI_ISteamUtils_GetAPICallFailureReason(void *self, uint64_t call) { return -1; }
            int standin_shutdowns(void) { return shut; }
            """, to: source)
        let library = scratch.url.appendingPathComponent("libsteam_api.dylib")
        let compile = Process()
        compile.executableURL = URL(fileURLWithPath: clang)
        compile.arguments = ["-dynamiclib", "-O1", "-o", library.path, source.path]
        compile.standardOutput = FileHandle.nullDevice
        compile.standardError = FileHandle.nullDevice
        try compile.run()
        compile.waitUntilExit()
        try #require(compile.terminationStatus == 0)

        var loader = SteamUGCLoader(path: library.path)
        loader.checkSignature = { _, _ in nil }
        loader.setVariable = { _, _ in }
        guard case .success(let loaded) = loader.load() else {
            Issue.record("the stand-in did not load")
            return
        }
        let (code, message) = loaded.initialise()
        #expect(code == 0 && message == "stand-in ready" && loaded.interfacesPresent)
        #expect(loaded.numSubscribed() == 7)
        var session = SteamUGCSession()
        session.sleep = { _ in }
        var lines: [SteamUGCResult] = []
        // initialise again inside the session: the stand-in allows it.
        let exit = session.run(.subscribe([3_900_000_101]), follow: nil, library: loaded) { lines.append($0) }
        #expect(exit == 0)
        let line = try #require(lines.first)
        #expect(line.result == .ok && line.eresult == 1 && line.id == "3900000101" && line.state?.raw == 0x5)
        #expect(line.bytesDownloaded == 3_000_000_000 && line.bytesTotal == 4_000_000_000)
        lines = []
        #expect(session.run(.unsubscribe([3_900_000_102]), follow: nil, library: loaded) { lines.append($0) } == 0)
        #expect(lines.first?.result == .ok && lines.first?.id == "3900000102")
        let handle = try #require(dlopen(library.path, RTLD_NOW | RTLD_LOCAL))
        typealias Count = @convention(c) () -> Int32
        let shutdowns = unsafeBitCast(try #require(dlsym(handle, "standin_shutdowns")), to: Count.self)
        #expect(shutdowns() == 2)
    }
}

// MARK: The window's client

/// Answers like the helper would, without a process.
struct ScriptedHelper: SteamUGCHelperRunning {
    let lines: [String]
    var exit = SteamUGCHelperExit(status: 0)
    let asked = AskedArguments()

    final class AskedArguments: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [[String]] = []
        private var limits: [Double] = []
        func add(_ arguments: [String], _ limit: Double) { lock.withLock { values.append(arguments); limits.append(limit) } }
        var all: [[String]] { lock.withLock { values } }
        var allLimits: [Double] { lock.withLock { limits } }
    }

    func run(arguments: [String], limit: Double, line: @escaping @Sendable (String) -> Void) async -> SteamUGCHelperExit {
        asked.add(arguments, limit)
        for text in lines { line(text) }
        return exit
    }
}

@Suite struct SteamUGCClientTests {
    @Test func subscribeOfAPresetAndItsBaseIsOneRunWithOneAnswerEach() async {
        let helper = ScriptedHelper(lines: [
            SteamUGCResult(result: .ok, eresult: 1, id: "3900000103", state: SteamUGCItemState(raw: 0x21)).json,
            SteamUGCResult(result: .failed, eresult: 15, id: "3900000900", state: SteamUGCItemState(raw: 0)).json,
        ])
        let client = SteamUGCClient(runner: helper)
        let results = await client.subscribe(["3900000103", "003900000900"])
        #expect(helper.asked.all == [["subscribe", "3900000103", "3900000900", "--json"]])
        #expect(helper.asked.allLimits == [50])
        #expect(results.map(\.result) == [.ok, .failed] && results.map(\.id) == ["3900000103", "3900000900"])
        #expect(results[1].russianText == "Steam отказал в доступе к этому файлу")
    }

    @Test func aRefusalBeforeTheSessionHoldsForEveryIdAndFallsBack() async {
        let helper = ScriptedHelper(lines: [SteamUGCResult(result: .steamNotRunning, detail: "no steam_osx process runs").json], exit: SteamUGCHelperExit(status: 3))
        let results = await SteamUGCClient(runner: helper).subscribe(["3900000101", "3900000102"])
        #expect(results.count == 2 && results.allSatisfy { $0.result == .steamNotRunning && $0.fallsBackToSteamPage })
        #expect(results.map(\.id) == ["3900000101", "3900000102"])
        #expect(results[0].russianText == "Steam не запущен")
    }

    @Test func noAnswerATimeoutAndABadIdAreSaid() async {
        let silent = ScriptedHelper(lines: ["not json"], exit: SteamUGCHelperExit(status: 9))
        let failed = await SteamUGCClient(runner: silent).state(["3900000101"])
        #expect(failed.first?.result == .failed && failed.first?.detail?.contains("status 9") == true)
        let slow = ScriptedHelper(lines: [], exit: SteamUGCHelperExit(status: 15, timedOut: true))
        #expect(await SteamUGCClient(runner: slow).unsubscribe(["3900000101"]).first?.result == .timeout)
        let missing = ScriptedHelper(lines: [], exit: SteamUGCHelperExit(status: 127, launchProblem: "not there"))
        #expect(await SteamUGCClient(runner: missing).count().fallsBackToSteamPage)
        let unused = ScriptedHelper(lines: [])
        let invalid = await SteamUGCClient(runner: unused).subscribe(["3900000101", "not an id"])
        #expect(invalid.map(\.result) == [.failed, .failed] && unused.asked.all.isEmpty)
        #expect(SteamUGCClient.helperURL(bundle: URL(fileURLWithPath: "/Applications/Driftglass.app")).path == "/Applications/Driftglass.app/Contents/Helpers/driftglass-steamugc")
    }

    @Test func followHandsOverEveryLineAndReturnsTheLast() async {
        let helper = ScriptedHelper(lines: [0x21, 0x11, 0x5].map { SteamUGCResult(result: .ok, id: "3900000101", state: SteamUGCItemState(raw: $0)).json })
        let seen = AskedArguments()
        let last = await SteamUGCClient(runner: helper).follow("3900000101", subscribeFirst: true) { seen.add([String($0.state?.raw ?? -1)], 0) }
        #expect(helper.asked.all == [["subscribe", "3900000101", "--follow", "3900000101", "--json"]])
        #expect(seen.all == [["33"], ["17"], ["5"]] && last.state?.isSettled == true)
    }

    typealias AskedArguments = ScriptedHelper.AskedArguments

    /// The real process runner against a helper written as a shell script in a scratch folder.
    @Test func theProcessRunnerReadsLinesEndsSlowHelpersAndClosesInputOnCancel() async throws {
        let scratch = Scratch("ugc-runner")
        defer { scratch.remove() }
        let script = scratch.url.appendingPathComponent("fake-helper")
        let marker = scratch.url.appendingPathComponent("input-closed")
        write("""
            #!/bin/sh
            case "$1" in
            lines) printf '%s\\n' '{"result":"ok","id":"1"}'; printf '%s' '{"result":"ok","id":"2"}'; exit 0 ;;
            slow) exec /bin/sleep 30 ;;
            wait) cat > /dev/null; touch '\(marker.path)'; exit 0 ;;
            esac
            exit 2
            """, to: script)
        chmod(script.path, 0o755)
        let runner = SteamUGCProcessRunner(executable: script)
        let lines = AskedArguments()
        let ended = await runner.run(arguments: ["lines"], limit: 10) { lines.add([$0], 0) }
        #expect(ended == SteamUGCHelperExit(status: 0) && lines.all == [["{\"result\":\"ok\",\"id\":\"1\"}"], ["{\"result\":\"ok\",\"id\":\"2\"}"]])

        let started = Date()
        let slow = await runner.run(arguments: ["slow"], limit: 0.5) { _ in }
        #expect(slow.timedOut && Date().timeIntervalSince(started) < 8)

        let task = Task { await runner.run(arguments: ["wait"], limit: 20) { _ in } }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        let cancelled = await task.value
        #expect(cancelled.status == 0 && !cancelled.timedOut && exists(marker))

        let absent = await SteamUGCProcessRunner(executable: scratch.url.appendingPathComponent("absent")).run(arguments: [], limit: 1) { _ in }
        #expect(absent.launchProblem != nil)
    }
}
