import Foundation
import Testing
@testable import AgentCore

@Suite("Remux cache naming")
struct CacheNamingTests {
    private let fingerprint = SourceFingerprint(path: "/Library/Wallpapers/Rainy Window (4K).webm", size: 1_234_567,
                                                modificationNanoseconds: 1_700_000_000_000_000_000)

    @Test func nameHasHashReadableStemAndMP4Extension() {
        let name = RemuxCache.fileName(for: fingerprint)
        #expect(name.wholeMatch(of: /[0-9a-f]{16}-Rainy-Window-4K\.mp4/) != nil)
    }

    @Test func nameIsStable() {
        #expect(RemuxCache.fileName(for: fingerprint) == RemuxCache.fileName(for: fingerprint))
    }

    @Test func aChangedFileGetsANewName() {
        let base = RemuxCache.fileName(for: fingerprint)
        let resized = SourceFingerprint(path: fingerprint.path, size: fingerprint.size + 1,
                                        modificationNanoseconds: fingerprint.modificationNanoseconds)
        let touched = SourceFingerprint(path: fingerprint.path, size: fingerprint.size,
                                        modificationNanoseconds: fingerprint.modificationNanoseconds + 1)
        let moved = SourceFingerprint(path: "/Other/Rainy Window (4K).webm", size: fingerprint.size,
                                      modificationNanoseconds: fingerprint.modificationNanoseconds)
        let names: Set<String> = [base, RemuxCache.fileName(for: resized), RemuxCache.fileName(for: touched), RemuxCache.fileName(for: moved)]
        #expect(names.count == 4)
    }

    @Test func stemsAreSafeFileNames() {
        #expect(RemuxCache.sanitizedStem("clip") == "clip")
        #expect(RemuxCache.sanitizedStem("my clip  (final).v2") == "my-clip-final-v2")
        #expect(RemuxCache.sanitizedStem("../../etc/passwd") == "etc-passwd")
        #expect(RemuxCache.sanitizedStem("Обои") == "video")
        #expect(RemuxCache.sanitizedStem("") == "video")
        #expect(RemuxCache.sanitizedStem(String(repeating: "a", count: 200)).count == 40)
        #expect(!RemuxCache.sanitizedStem("a/b\\c:d*e").contains("/"))
    }

    @Test func fingerprintFollowsTheFile() throws {
        let scratch = try Scratch()
        let file = try scratch.write("a.webm", "12345")
        let first = try RemuxCache.fingerprint(of: file)
        #expect(first.size == 5)
        #expect(first.path == file.path)
        try Data("123456".utf8).write(to: file)
        #expect(try RemuxCache.fingerprint(of: file) != first)
        #expect(throws: (any Error).self) { try RemuxCache.fingerprint(of: scratch.url.appendingPathComponent("none")) }
    }

    @Test func ffmpegArgumentsCopyStreamsAndNeverReencode() {
        let withAudio = RemuxCache.ffmpegArguments(input: "/in/a.webm", output: "/out/a.mp4", includeAudio: true)
        #expect(withAudio.first == "-nostdin")
        #expect(withAudio.last == "/out/a.mp4")
        #expect(Array(withAudio.drop { $0 != "-c" }.prefix(2)) == ["-c", "copy"])
        #expect(withAudio.contains("0:a:0?"))
        #expect(Array(withAudio.drop { $0 != "-i" }.prefix(2)) == ["-i", "/in/a.webm"])
        let videoOnly = RemuxCache.ffmpegArguments(input: "/in/a.webm", output: "/out/a.mp4", includeAudio: false)
        #expect(videoOnly.contains("-an"))
        #expect(!videoOnly.contains("0:a:0?"))
        for arguments in [withAudio, videoOnly] {
            #expect(!arguments.contains("-c:v"))
            #expect(!arguments.contains("-tag:v"))
            #expect(Array(arguments.drop { $0 != "-f" }.prefix(2)) == ["-f", "mp4"])
            // Capital V: a real video stream. Cover art of an audio file does not count as one.
            #expect(Array(arguments.drop { $0 != "-map" }.prefix(2)) == ["-map", "0:V:0"])
        }
    }

    @Test func ffmpegArgumentsCanForceTheVideoTag() {
        let tagged = RemuxCache.ffmpegArguments(input: "/in/a.mkv", output: "/out/a.mp4", includeAudio: true, videoTag: RemuxCache.hevcTag)
        #expect(Array(tagged.drop { $0 != "-tag:v" }.prefix(2)) == ["-tag:v", "hvc1"])
        #expect(Array(tagged.drop { $0 != "-c" }.prefix(2)) == ["-c", "copy"])
        #expect(tagged.last == "/out/a.mp4")
        // An output option: it stands after the input and before the output file.
        #expect(tagged.firstIndex(of: "-tag:v")! > tagged.firstIndex(of: "-i")!)
    }

    @Test func partialCopiesOfDeadAgentsAreRemoved() throws {
        let scratch = try Scratch()
        let cache = scratch.url.appendingPathComponent("cache/remux")
        try scratch.write("cache/remux/.partial-4242-AAAA.mp4", "half a file")
        try scratch.write("cache/remux/.partial-4243-BBBB.mp4", "being written by a living agent")
        try scratch.write("cache/remux/.partial-\(getpid())-CCCC.mp4", "being written by this process")
        try scratch.write("cache/remux/.partial-unreadable.mp4", "no pid in the name")
        try scratch.write("cache/remux/0123456789abcdef-clip.mp4", "a finished copy")
        let remuxer = Remuxer(cacheDirectory: cache, ffmpeg: nil)
        let removed = remuxer.removeStaleLeftovers { $0 == 4243 }
        #expect(removed == [".partial-4242-AAAA.mp4"])
        let left = try FileManager.default.contentsOfDirectory(atPath: cache.path).sorted()
        #expect(left == [".partial-\(getpid())-CCCC.mp4", ".partial-4243-BBBB.mp4", ".partial-unreadable.mp4", "0123456789abcdef-clip.mp4"].sorted())
        // A cache folder that does not exist yet is not an error.
        #expect(Remuxer(cacheDirectory: scratch.url.appendingPathComponent("none"), ffmpeg: nil).removeStaleLeftovers().isEmpty)
    }

    @Test func ffmpegIsFoundOnlyWhereItIsExecutable() {
        let present: Set<String> = ["/usr/local/bin/ffmpeg"]
        let found = RemuxCache.locateFFmpeg(environment: [:], candidates: ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]) { present.contains($0) }
        #expect(found?.path == "/usr/local/bin/ffmpeg")
        #expect(RemuxCache.locateFFmpeg(environment: [:], candidates: ["/opt/homebrew/bin/ffmpeg"]) { _ in false } == nil)
    }

    @Test func anOverrideNeverFallsBack() {
        let environment = [RemuxCache.ffmpegVariable: "/nonexistent/ffmpeg"]
        #expect(RemuxCache.locateFFmpeg(environment: environment, candidates: ["/opt/homebrew/bin/ffmpeg"]) { $0 == "/opt/homebrew/bin/ffmpeg" } == nil)
        let good = [RemuxCache.ffmpegVariable: "/custom/ffmpeg"]
        #expect(RemuxCache.locateFFmpeg(environment: good, candidates: []) { $0 == "/custom/ffmpeg" }?.path == "/custom/ffmpeg")
    }

    @Test func evictionRemovesLeastRecentlyUsedFirstAndSparesFilesInUse() {
        let now = Date()
        let entries = [
            CacheEntry(name: "old.mp4", size: 400, lastUsed: now.addingTimeInterval(-300)),
            CacheEntry(name: "playing.mp4", size: 400, lastUsed: now.addingTimeInterval(-200)),
            CacheEntry(name: "recent.mp4", size: 400, lastUsed: now.addingTimeInterval(-100)),
        ]
        #expect(RemuxCache.evictionPlan(entries: entries, limitBytes: 1200, keep: []) == [])
        #expect(RemuxCache.evictionPlan(entries: entries, limitBytes: 1000, keep: []) == ["old.mp4"])
        #expect(RemuxCache.evictionPlan(entries: entries, limitBytes: 500, keep: []) == ["old.mp4", "playing.mp4"])
        #expect(RemuxCache.evictionPlan(entries: entries, limitBytes: 500, keep: ["playing.mp4"]) == ["old.mp4", "recent.mp4"])
        // Nothing may be removed: the plan is empty even though the limit is exceeded.
        #expect(RemuxCache.evictionPlan(entries: entries, limitBytes: 0, keep: ["old.mp4", "playing.mp4", "recent.mp4"]) == [])
    }
}

@Suite("Run-time paths")
struct RuntimePathsTests {
    @Test func defaultLocationIsInApplicationSupport() {
        let paths = RuntimePaths.resolve(environment: [:], home: URL(fileURLWithPath: "/Users/someone"))
        #expect(paths.directory.path == "/Users/someone/Library/Application Support/Driftglass")
        #expect(paths.socket.path == "/Users/someone/Library/Application Support/Driftglass/agent.sock")
        #expect(paths.log.lastPathComponent == "agent.log")
        #expect(paths.remuxCache.path == "/Users/someone/Library/Application Support/Driftglass/cache/remux")
    }

    @Test func environmentOverrideMovesEverything() {
        let paths = RuntimePaths.resolve(environment: [RuntimePaths.overrideVariable: "/tmp/dg-test"], home: URL(fileURLWithPath: "/Users/someone"))
        #expect(paths.socket.path == "/tmp/dg-test/agent.sock")
        // A relative override is ignored rather than guessed at.
        let ignored = RuntimePaths.resolve(environment: [RuntimePaths.overrideVariable: "relative"], home: URL(fileURLWithPath: "/Users/someone"))
        #expect(ignored.directory.path == "/Users/someone/Library/Application Support/Driftglass")
    }

    /// Review of 2026-11-28: the audio interlock lets only the default run-time directory start
    /// the audio helper. A DRIFTGLASS_RUNTIME_DIR that is set at all, even empty or relative,
    /// never counts as the default, and the agent refuses such a value.
    @Test func aSetButUnusableOverrideIsNeverTheDefaultLocation() {
        let home = URL(fileURLWithPath: "/Users/someone")
        for value in ["", "relative", "./rt", " /tmp/x"] {
            let paths = RuntimePaths.resolve(environment: [RuntimePaths.overrideVariable: value], home: home)
            #expect(!paths.isDefaultLocation, "\"\(value)\"")
            #expect(RuntimePaths.overrideProblem(environment: [RuntimePaths.overrideVariable: value])?.contains("not an absolute path") == true)
        }
        #expect(RuntimePaths.resolve(environment: [:], home: home).isDefaultLocation)
        #expect(RuntimePaths.overrideProblem(environment: [:]) == nil)
        #expect(RuntimePaths.overrideProblem(environment: [RuntimePaths.overrideVariable: "/tmp/dg"]) == nil)
    }

    private func mode(_ url: URL) throws -> Int? {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    }

    @Test func prepareCreatesAnOwnerOnlyDirectory() throws {
        let scratch = try Scratch()
        let paths = RuntimePaths(directory: scratch.url.appendingPathComponent("deep/er/rt"))
        try paths.prepare()
        #expect(try mode(paths.directory) == 0o700)
        // A second start finds it as it should be.
        try paths.prepare()
        #expect(try mode(paths.directory) == 0o700)
    }

    @Test func aNamedDirectoryThatIsOpenToOthersIsRefusedAndLeftAlone() throws {
        let scratch = try Scratch()
        let shared = scratch.url.appendingPathComponent("shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        try scratch.write("shared/someone-elses-file", "x")
        let paths = RuntimePaths(directory: shared)  // as with --runtime-dir or DRIFTGLASS_RUNTIME_DIR
        #expect(!paths.isDefaultLocation)
        #expect(throws: RuntimePaths.PrepareError.self) { try paths.prepare() }
        #expect(try mode(shared) == 0o755)
        do {
            try paths.prepare()
        } catch {
            #expect("\(error)".contains("mode 755"))
            #expect("\(error)".contains("chmod 700"))
        }
        // Owner-only already: accepted as it is.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shared.path)
        try paths.prepare()
        #expect(try mode(shared) == 0o700)
    }

    @Test func theApplicationsOwnFolderIsTightened() throws {
        let scratch = try Scratch()
        let own = scratch.url.appendingPathComponent("Driftglass")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        try RuntimePaths(directory: own, isDefaultLocation: true).prepare()
        #expect(try mode(own) == 0o700)
        #expect(RuntimePaths.resolve(environment: [:], home: scratch.url).isDefaultLocation)
        #expect(!RuntimePaths.resolve(environment: [RuntimePaths.overrideVariable: "/tmp/x"], home: scratch.url).isDefaultLocation)
        #expect(try !AgentOptions.parse(["--runtime-dir", "/tmp/x"]).runtimePaths(environment: [:]).isDefaultLocation)
    }

    @Test func aFileInPlaceOfTheDirectoryIsRefused() throws {
        let scratch = try Scratch()
        let file = try scratch.write("not-a-folder", "x")
        #expect(throws: RuntimePaths.PrepareError.self) { try RuntimePaths(directory: file).prepare() }
    }
}

@Suite("Window level and layer size")
struct WindowLevelTests {
    private let desktop = -2147483623
    private let icons = -2147483603

    @Test func levelsFollowTheSystemValues() {
        #expect(WindowLevelChoice.desktop.level(desktop: desktop, desktopIcon: icons) == desktop)
        #expect(WindowLevelChoice.desktopPlusOne.level(desktop: desktop, desktopIcon: icons) == desktop + 1)
        #expect(WindowLevelChoice.belowIcons.level(desktop: desktop, desktopIcon: icons) == icons - 1)
    }

    @Test func everyChoiceStaysBetweenSystemWallpaperAndIcons() {
        for choice in WindowLevelChoice.allCases {
            let level = choice.level(desktop: desktop, desktopIcon: icons)
            #expect(level >= desktop && level < icons)
        }
    }

    @Test func namesParse() {
        for choice in WindowLevelChoice.allCases {
            #expect(WindowLevelChoice(argument: choice.rawValue) == choice)
        }
        #expect(WindowLevelChoice(argument: "Below_Icons") == .belowIcons)
        #expect(WindowLevelChoice(argument: "floating") == nil)
    }

    @Test func layerIsCappedAtThePanelOnAScaledMode() {
        // This Mac: 1470x956 points at 2x backing (2940x1912) on a 2560x1664 panel.
        let scale = LayerSizing.cappedScale(pointWidth: 1470, pointHeight: 956, backingScale: 2,
                                            panelPixelWidth: 2560, panelPixelHeight: 1664)
        let pixels = LayerSizing.pixelSize(pointWidth: 1470, pointHeight: 956, scale: scale)
        #expect(scale < 2)
        #expect(pixels.width <= 2560 && pixels.height <= 1664)
        #expect(pixels.width == 2559 || pixels.width == 2560)
    }

    @Test func layerKeepsTheBackingScaleWhenItFits() {
        // Default mode of the same panel: 1280x832 points at 2x is exactly the panel.
        #expect(LayerSizing.cappedScale(pointWidth: 1280, pointHeight: 832, backingScale: 2, panelPixelWidth: 2560, panelPixelHeight: 1664) == 2)
        // A plain 1x external display.
        #expect(LayerSizing.cappedScale(pointWidth: 1920, pointHeight: 1080, backingScale: 1, panelPixelWidth: 1920, panelPixelHeight: 1080) == 1)
        // Unknown panel size: no cap is invented.
        #expect(LayerSizing.cappedScale(pointWidth: 1470, pointHeight: 956, backingScale: 2, panelPixelWidth: nil, panelPixelHeight: nil) == 2)
    }
}

@Suite("Persisted state")
struct PersistedStateTests {
    @Test func setForAllDisplaysReplacesPerDisplayEntries() {
        var state = PersistedState()
        state.recordSet(path: "/a.mp4", muted: true, displayUUID: "D1")
        state.recordSet(path: "/b.mp4", muted: false, displayUUID: nil)
        #expect(state.entry(forDisplayUUID: "D1") == PersistedState.Entry(path: "/b.mp4", muted: false))
        #expect(state.entry(forDisplayUUID: "D2") == PersistedState.Entry(path: "/b.mp4", muted: false))
        #expect(state.entry(forDisplayUUID: nil) == PersistedState.Entry(path: "/b.mp4", muted: false))
    }

    @Test func perDisplayEntryWinsOverTheGeneralOne() {
        var state = PersistedState()
        state.recordSet(path: "/all.mp4", muted: true, displayUUID: nil)
        state.recordSet(path: "/one.mp4", muted: true, displayUUID: "D1")
        #expect(state.entry(forDisplayUUID: "D1")?.path == "/one.mp4")
        #expect(state.entry(forDisplayUUID: "D2")?.path == "/all.mp4")
    }

    @Test func stopOnOneDisplayDoesNotFallBack() {
        var state = PersistedState()
        state.recordSet(path: "/all.mp4", muted: true, displayUUID: nil)
        state.recordStop(displayUUID: "D1")
        #expect(state.entry(forDisplayUUID: "D1") == nil)
        #expect(state.entry(forDisplayUUID: "D2")?.path == "/all.mp4")
        state.recordStop(displayUUID: nil)
        #expect(state.entry(forDisplayUUID: "D2") == nil)
        #expect(state.displays.isEmpty)
    }

    @Test func aDisplayStoppedDuringASetForAllKeepsItsStop() {
        var state = PersistedState()
        state.recordSet(path: "/old.mp4", muted: true, displayUUID: "B")
        // `set` for all displays is still remuxing when display A is stopped; then the set completes.
        state.recordStop(displayUUID: "A")
        state.recordSet(path: "/new.webm", muted: true, displayUUID: nil, stoppedMeanwhile: ["A"])
        #expect(state.entry(forDisplayUUID: "A") == nil)
        #expect(state.entry(forDisplayUUID: "B")?.path == "/new.webm")
        #expect(state.entry(forDisplayUUID: nil)?.path == "/new.webm")
        // For a set on one display the list has no meaning.
        state.recordSet(path: "/one.mp4", muted: true, displayUUID: "B", stoppedMeanwhile: ["A"])
        #expect(state.entry(forDisplayUUID: "A") == nil)
        #expect(state.entry(forDisplayUUID: "B")?.path == "/one.mp4")
    }

    @Test func propertiesAndTheNetworkSwitchAreSavedWithTheWallpaper() throws {
        var state = PersistedState()
        state.recordSet(path: "/items/web", muted: true, displayUUID: nil, properties: ["speed": .number(4), "glow": .bool(false)], allowNetwork: true)
        #expect(state.entry(forDisplayUUID: "D1")?.properties == ["speed": .number(4), "glow": .bool(false)])
        #expect(state.entry(forDisplayUUID: "D1")?.allowNetwork == true)

        // A later set without them starts from the defaults again.
        state.recordSet(path: "/items/web", muted: true, displayUUID: nil)
        #expect(state.entry(forDisplayUUID: "D1")?.properties == nil)
        #expect(state.entry(forDisplayUUID: "D1")?.allowNetwork == nil)

        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent("agent-state.json")
        state.recordSet(path: "/items/web", muted: false, displayUUID: "D1", properties: ["tint": .string("1 0 0"), "n": .number(2.5)], allowNetwork: false)
        try state.save(to: file)
        #expect(try PersistedState.load(from: file) == state)
        // What says nothing is not written: the file of a video wallpaper is the one of increment 1.
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("allowNetwork"))
        #expect(text.contains("\"tint\" : \"1 0 0\""))
    }

    @Test func aChangeOfPropertiesUpdatesTheEntryThatRestoresTheDisplay() {
        var state = PersistedState()
        state.recordSet(path: "/items/all", muted: true, displayUUID: nil, properties: ["speed": .number(1)])
        state.recordSet(path: "/items/one", muted: true, displayUUID: "D1")

        // D1 has its own entry; D2 is restored from the entry for all displays.
        state.recordProperties(["glow": .bool(true)], path: "/items/one", displayUUID: "D1")
        state.recordProperties(["speed": .number(9)], path: "/items/all", displayUUID: "D2")
        #expect(state.entry(forDisplayUUID: "D1")?.properties == ["glow": .bool(true)])
        #expect(state.entry(forDisplayUUID: "D2")?.properties == ["speed": .number(9)])
        #expect(state.displays["D2"] == nil)

        // No overrides left: the key goes.
        state.recordProperties([:], path: "/items/one", displayUUID: "D1")
        #expect(state.entry(forDisplayUUID: "D1")?.properties == nil)

        // Another wallpaper than the saved one is showing (a failed restore, say): nothing is touched.
        state.recordProperties(["speed": .number(3)], path: "/items/other", displayUUID: "D2")
        #expect(state.entry(forDisplayUUID: "D2")?.properties == ["speed": .number(9)])
        // A display that was stopped on its own stays stopped.
        state.recordStop(displayUUID: "D3")
        state.recordProperties(["speed": .number(3)], path: "/items/all", displayUUID: "D3")
        #expect(state.entry(forDisplayUUID: "D3") == nil)
        #expect(state.entry(forDisplayUUID: "D2")?.properties == ["speed": .number(9)])
    }

    @Test func aStateFileOfIncrementOneStillLoads() throws {
        let scratch = try Scratch()
        let file = try scratch.write("agent-state.json", #"{"version":1,"all":{"path":"/a.mp4","muted":true},"displays":{"D1":{"muted":true}}}"#)
        let state = try PersistedState.load(from: file)
        #expect(state.entry(forDisplayUUID: "D2") == PersistedState.Entry(path: "/a.mp4", muted: true))
        #expect(state.entry(forDisplayUUID: "D1") == nil)
    }

    @Test func savesAndLoads() throws {
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent("agent-state.json")
        var state = PersistedState()
        state.recordSet(path: "/Library/Wallpapers/Обои 1.mp4", muted: false, displayUUID: nil)
        state.recordStop(displayUUID: "D9")
        try state.save(to: file)
        #expect(try PersistedState.load(from: file) == state)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
        #expect(throws: (any Error).self) { try PersistedState.load(from: scratch.url.appendingPathComponent("none.json")) }
    }
}

@Suite("Single instance and log")
struct ProcessSupportTests {
    @Test func secondLockIsRefusedUntilTheFirstIsReleased() throws {
        let scratch = try Scratch()
        let path = scratch.url.appendingPathComponent("agent.lock").path
        let first = SingleInstanceLock(path: path)
        let second = SingleInstanceLock(path: path)
        #expect(try first.acquire())
        #expect(try first.acquire())  // idempotent for the holder
        #expect(try !second.acquire())
        #expect(second.holderPID() == getpid())
        first.release()
        #expect(try second.acquire())
    }

    @Test func logAppendsTimestampedLinesAndRotates() throws {
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent("agent.log")
        let log = FileLog(url: file, maxBytes: 200)
        log.write("first line")
        log.write("second line")
        let text = try String(contentsOf: file, encoding: .utf8)
        let lines = text.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].hasSuffix(" first line"))
        #expect(lines[0].first?.isNumber == true)
        for index in 0..<10 { log.write("filler \(index) " + String(repeating: "x", count: 40)) }
        #expect(FileManager.default.fileExists(atPath: file.path + ".1"))
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        #expect(size < 400)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    @Test func textFromOutsideCannotStartALogLineOfItsOwn() throws {
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent("agent.log")
        let log = FileLog(url: file)
        log.write("request rejected: unknown request \"bogus\nINJECTED log line\r\n2026-01-01T00:00:00 forged\u{2028}x\" (known: set)")
        log.write("request: " + String(repeating: "p", count: 5000))
        let text = try String(contentsOf: file, encoding: .utf8)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        #expect(lines.count == 2)
        #expect(lines[0].contains(#"bogus\nINJECTED log line\r\n2026-01-01T00:00:00 forged\u{2028}x"#))
        #expect(lines.allSatisfy { $0.first?.isNumber == true })
        #expect(lines[1].utf8.count < LogText.defaultLimit + 100)
        #expect(lines[1].hasSuffix("more bytes)"))
    }

    @Test func logTextIsEscapedAndCut() {
        #expect(LogText.sanitized("plain text, ünïcödé and /a path/with spaces") == "plain text, ünïcödé and /a path/with spaces")
        #expect(LogText.sanitized("a\nb\rc\td\u{0}e\u{1B}[31mf\u{7F}g\u{85}h") == #"a\nb\rc\td\u{0}e\u{1b}[31mf\u{7f}g\u{85}h"#)
        #expect(LogText.sanitized(String(repeating: "x", count: 40), limit: 10) == "xxxxxxxxxx ... (30 more bytes)")
        #expect(LogText.sanitized(String(repeating: "x", count: 10), limit: 10) == "xxxxxxxxxx")
        // Never cut inside a character.
        #expect(LogText.sanitized("ééééé", limit: 5) == "éé ... (6 more bytes)")
        #expect(!LogText.sanitized(String(repeating: "\n", count: 3000)).contains("\n"))
    }
}
