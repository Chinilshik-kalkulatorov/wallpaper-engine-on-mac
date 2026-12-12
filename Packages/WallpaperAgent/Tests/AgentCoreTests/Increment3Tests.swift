import Foundation
import Testing
@testable import AgentCore

/// The additions of the "Increment 3 contract" (docs/02-architecture.md) that need no screen:
/// codes, capabilities, the mute and quit requests, scene items, the engine registry, where
/// things are found at run time, and the restore guard.
@Suite("Error codes and capabilities")
struct ErrorCodeTests {
    @Test func theCodesOfTheContractAreSpelledAsWritten() {
        let contract = ["bad-request", "not-found", "unsupported-kind", "unsupported-media", "assets-missing",
                        "scene-host-missing", "scene-load-failed", "renderer-failed", "invalid-property", "no-wallpaper",
                        "no-display", "cancelled", "busy", "internal"]
        let ours = ErrorCode.allCases.map(\.rawValue)
        for code in contract { #expect(ours.contains(code), "\(code) is missing") }
        // Codes were added; the contract allows that. (`scene-incomplete` is increment 4's and
        // only ever stands in `renderer.scene.tried`; `no-playlist` answers `next` and
        // `previous` for a display without a playlist; `scene-blank` is increment 5's and, like
        // `scene-incomplete`, only ever stands in `renderer.scene.tried`.)
        // (`no-snapshot` is increment 11's: `snapshot restore` with nothing held.)
        // (`no-playlist-step` is round 2 of 1.0.0: `next` for a playlist the clock drives.)
        // (`no-profile` is round 3 of 1.0.0: a profile, a playlist or a profile of a rule that is not there.)
        #expect(Set(ours).subtracting(contract) == ["invalid-item", "scene-incomplete", "no-playlist", "scene-blank", "audio-unavailable",
                                                         "screensaver-blocked", "no-snapshot", "no-playlist-step", "no-profile"])
    }

    @Test func theCapabilitiesOfTheContractAreSpelledAsWritten() {
        #expect(AgentCapability.allCases.map(\.rawValue)
            == ["video", "web", "scene", "set-properties", "mute", "error-codes", "restart-safe", "scene-engines", "options",
                "playlist", "rules", "clicks", "picture-check", "audio", "screensaver", "layout", "snapshot", "preset-files", "steam-row",
                "playlist-modes", "playback-rules", "other-audio", "quality", "stop-play", "catalogue",
                "app-rules", "hotkeys", "profiles", "screensaver-displays", "image", "web-user-files", "reset-web-storage", "set-transition",
                "pause-picture"])
    }

    @Test func aFailedReplyCarriesItsCodeNextToItsText() throws {
        let state = AgentState(pid: 7, level: "desktop", levelValue: -1, displays: [],
                               process: ProcessStats(footprintBytes: 1, cpuSeconds: 0, uptimeSeconds: 0))
        let failed = ControlReply(failure: Failure(.assetsMissing, "no base files"), state: state)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(failed.encodedLine().utf8)) as? [String: Any])
        #expect(object["ok"] as? Bool == false)
        #expect(object["error"] as? String == "no base files")
        #expect(object["code"] as? String == "assets-missing")
        let stateObject = try #require(object["state"] as? [String: Any])
        #expect(stateObject["capabilities"] as? [String] == AgentCapability.allCases.map(\.rawValue))
        #expect(stateObject["restoreSkipped"] == nil)
        #expect(stateObject["version"] as? Int == 2)

        let fine = ControlReply(failure: nil, state: state)
        let fineObject = try #require(try JSONSerialization.jsonObject(with: Data(fine.encodedLine().utf8)) as? [String: Any])
        #expect(fineObject["ok"] as? Bool == true)
        #expect(fineObject["code"] == nil && fineObject["error"] == nil)
        #expect(try ControlReply.decode(line: failed.encodedLine()) == failed)
    }

    @Test func aReplyOfAnOlderAgentStillDecodes() throws {
        // What agent 0.2 sent: no code, no capabilities, no restoreSkipped.
        let line = #"{"ok":false,"error":"old","state":{"version":2,"pid":1,"level":"desktop","levelValue":-5,"displays":[],"#
            + #""process":{"footprintBytes":1,"cpuSeconds":0,"uptimeSeconds":0}}}"#
        let reply = try ControlReply.decode(line: line)
        #expect(reply.code == nil)
        #expect(reply.state.capabilities == nil)
        #expect(reply.state.restoreSkipped == nil)
    }

    @Test func aCodeThisClientDoesNotKnowIsStillRead() throws {
        let state = AgentState(pid: 7, level: "desktop", levelValue: -1, displays: [],
                               process: ProcessStats(footprintBytes: 1, cpuSeconds: 0, uptimeSeconds: 0))
        var reply = ControlReply(ok: false, error: "x", code: "some-code-of-the-future", state: state)
        reply = try ControlReply.decode(line: reply.encodedLine())
        #expect(reply.code == "some-code-of-the-future")
    }

    @Test func severalFailuresOfOneRequestBecomeOne() {
        #expect(Failure.joined([]) == nil)
        let joined = Failure.joined([Failure(.sceneLoadFailed, "a").prefixed("display 1: "), Failure(.cancelled, "b").prefixed("display 2: ")])
        #expect(joined == Failure(.sceneLoadFailed, "display 1: a; display 2: b"))
    }

    @Test func itemErrorsHaveTheirCodes() {
        #expect(ItemError.notAbsolute("a").code == .badRequest)
        #expect(ItemError.notFound("/a").code == .notFound)
        #expect(ItemError.mediaMissing("/a").code == .notFound)
        #expect(ItemError.presetBaseMissing(dependency: "1", searched: []).code == .notFound)
        #expect(ItemError.sceneMissing("x").code == .notFound)
        #expect(ItemError.notARegularFile("/a").code == .unsupportedMedia)
        #expect(ItemError.unsupportedType("application").code == .unsupportedKind)
        #expect(ItemError.presetOfPreset("1").code == .unsupportedKind)
        #expect(ItemError.projectMissing("/a").code == .invalidItem)
        #expect(ItemError.projectInvalid("x").code == .invalidItem)
        #expect(ItemError.projectUnreadable("x").code == .invalidItem)
        #expect(ItemError.missingFileField.code == .invalidItem)
        #expect(ItemError.mediaOutsideItem("../x").code == .invalidItem)
        #expect(ItemError.presetWithoutDependency.code == .invalidItem)
        #expect(RendererError("x").code == .rendererFailed)
        #expect(RendererError("x", code: .sceneLoadFailed).failure == Failure(.sceneLoadFailed, "x"))
    }
}

@Suite("Mute and quit requests")
struct MuteRequestTests {
    @Test func muteIsParsedAndWrittenAsInTheContract() {
        #expect(ControlRequest.parse(line: #"{"request":"mute","muted":true}"#) == .success(.mute(muted: true, display: nil)))
        #expect(ControlRequest.parse(line: #"{"request":"mute","muted":false,"display":3}"#) == .success(.mute(muted: false, display: 3)))
        #expect(ControlRequest.mute(muted: false, display: 3).encodedLine() == #"{"display":3,"muted":false,"request":"mute"}"#)
        #expect(ControlRequest.mute(muted: true, display: nil).encodedLine() == #"{"muted":true,"request":"mute"}"#)
        #expect(ControlRequest.mute(muted: true, display: nil).name == "mute")
    }

    @Test func muteNeedsABoolean() {
        for line in [#"{"request":"mute"}"#, #"{"request":"mute","muted":null}"#] {
            guard case .failure(let error) = ControlRequest.parse(line: line) else { Issue.record("accepted \(line)"); continue }
            #expect(error.message.contains("needs \"muted\""), "\(error.message)")
        }
        for line in [#"{"request":"mute","muted":1}"#, #"{"request":"mute","muted":"yes"}"#] {
            guard case .failure(let error) = ControlRequest.parse(line: line) else { Issue.record("accepted \(line)"); continue }
            #expect(error.message.contains("must be true or false"), "\(error.message)")
        }
    }

    @Test func quitIsARequest() {
        #expect(ControlRequest.parse(line: #"{"request":"quit"}"#) == .success(.quit))
        #expect(ControlRequest.quit.encodedLine() == #"{"request":"quit"}"#)
        guard case .failure(let error) = ControlRequest.parse(line: #"{"request":"nope"}"#) else { Issue.record("accepted"); return }
        #expect(error.message.contains("mute") && error.message.contains("quit"))
    }

    @Test func theClientHasMuteUnmuteAndCapabilities() throws {
        func parse(_ arguments: String...) throws -> ClientInvocation {
            try ClientInvocation.parse(arguments, currentDirectory: "/cwd", home: "/home")
        }
        #expect(try parse("mute").action == .request(.mute(muted: true, display: nil)))
        #expect(try parse("unmute", "--display", "2").action == .request(.mute(muted: false, display: 2)))
        #expect(try parse("capabilities").action == .capabilities)
        #expect(throws: UsageError.self) { try parse("mute", "extra") }
        #expect(throws: UsageError.self) { try parse("capabilities", "--display", "1") }
        #expect(ClientInvocation.usage.contains("mute | unmute"))
    }

    @Test func theSoundSwitchIsSavedWithTheWallpaper() {
        var state = PersistedState()
        state.recordSet(path: "/a", muted: true, displayUUID: nil)
        state.recordMuted(false, path: "/a", displayUUID: "U1")
        #expect(state.all?.muted == false, "a display without an entry of its own is restored from the entry for all")
        // Another wallpaper than the saved one: nothing is recorded.
        state.recordMuted(true, path: "/other", displayUUID: nil)
        #expect(state.all?.muted == false)

        state.recordSet(path: "/b", muted: true, displayUUID: "U1")
        state.recordMuted(false, path: "/b", displayUUID: "U1")
        #expect(state.displays["U1"]?.muted == false)
        #expect(state.all?.muted == false && state.all?.path == "/a")
        state.recordMuted(true, path: "/a", displayUUID: "U1")
        #expect(state.displays["U1"]?.muted == false, "the display's own entry names /b")
    }
}

@Suite("Scene items")
struct SceneItemTests {
    @Test func aLooseSceneResolvesToASceneItem() throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"type":"scene","file":"scene.json","title":"Loose","preview":"preview.jpg","#
            + #""general":{"properties":{"tint":{"type":"color","value":"1 0 0","text":"Tint"}}}}"#)
        let scene = try scratch.write("item/scene.json", "{}")
        try scratch.write("item/preview.jpg", "x")
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get()
        #expect(item.kind == .scene)
        #expect(item.kind.rawValue == "scene")
        #expect(item.payload.path == scene.path)
        #expect(item.folder?.path == scratch.url.appendingPathComponent("item").path)
        #expect(item.title == "Loose")
        #expect(item.preview?.lastPathComponent == "preview.jpg")
        #expect(item.properties.map(\.name) == ["tint"])
    }

    @Test func aPackagedSceneResolvesToItsPackage() throws {
        let scratch = try Scratch()
        // The project names scene.json, which only exists inside the package.
        try scratch.write("item/project.json", #"{"type":"scene","file":"scene.json"}"#)
        let package = try scratch.write("item/scene.pkg", "PKGV0001")
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item/project.json").path).get()
        #expect(item.kind == .scene)
        #expect(item.payload.path == package.path)
        #expect(item.title == "item")
    }

    @Test func aSceneWithNothingToShowSaysSo() throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"type":"scene","file":"scene.json"}"#)
        guard case .failure(let error) = ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path),
              case .sceneMissing(let reason) = error else {
            Issue.record("a scene without a scene file was accepted")
            return
        }
        #expect(reason.contains("scene.pkg"))
        #expect(error.description.contains("nothing to show"))
        #expect(error.code == .notFound)
    }

    @Test func applicationsStayUnsupportedAndSayWhatIs() {
        let text = ItemError.unsupportedType("application").description
        #expect(text == "wallpaper type \"application\" is not supported by the agent (video, web and scene are)")
    }
}

@Suite("Scene engines and where things are found")
struct SceneEngineTests {
    @Test func theRegistryNamesItsHostsAndVariables() throws {
        let mirage = try #require(SceneEngines.entry(named: "mirage"))
        #expect(mirage.executableName == "driftglass-scenehost-mirage")
        #expect(mirage.environmentVariable == "DRIFTGLASS_SCENEHOST_MIRAGE")
        #expect(SceneEngines.entry(named: "MIRAGE") == mirage)
        #expect(SceneEngines.entry(named: "nothing") == nil)
        // Since increment 4 the registry holds two engines; the order is its own test.
        #expect(SceneEngines.all.contains(mirage) && SceneEngines.all.count == 2)
        // A name with other characters still gives a usable variable name.
        #expect(SceneEngineEntry(name: "wallpaper-machine.2").environmentVariable == "DRIFTGLASS_SCENEHOST_WALLPAPER_MACHINE_2")
        #expect(SceneEngineEntry(name: "wallpaper-machine.2").executableName == "driftglass-scenehost-wallpaper-machine.2")
    }

    @Test func theEngineIsTheFirstOfTheRegistryUnlessNamed() throws {
        #expect(try SceneEngines.choose(environment: [:]).get().name == SceneEngines.all[0].name)
        #expect(try SceneEngines.choose(environment: [SceneEngines.engineVariable: "mirage"]).get().name == "mirage")
        guard case .failure(let failure) = SceneEngines.choose(environment: [SceneEngines.engineVariable: "unreal"]) else {
            Issue.record("an engine that is not registered was chosen")
            return
        }
        #expect(failure.code == .sceneHostMissing)
        #expect(failure.message.contains("\"unreal\"") && failure.message.contains("mirage"))
    }

    private func executable(_ scratch: Scratch, _ relative: String) throws -> URL {
        let url = try scratch.write(relative, "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test func theHostIsLookedForInThreePlacesInOrder() throws {
        let scratch = try Scratch()
        let entry = SceneEngineEntry(name: "mirage")
        let agent = try executable(scratch, "bin/driftglass-agent")
        let hosts = scratch.url.appendingPathComponent("runtime/hosts", isDirectory: true)
        func locate(_ environment: [String: String] = [:]) -> Result<URL, Failure> {
            SceneEngines.locateHost(entry, environment: environment, agentExecutable: agent, hostsDirectory: hosts)
        }

        // Nowhere: the code, and the text says where it looked and how to name it.
        guard case .failure(let missing) = locate() else { Issue.record("found a host that does not exist"); return }
        #expect(missing.code == .sceneHostMissing)
        #expect(missing.message.contains("bin/driftglass-scenehost-mirage"))
        #expect(missing.message.contains("runtime/hosts/driftglass-scenehost-mirage"))
        #expect(missing.message.contains("DRIFTGLASS_SCENEHOST_MIRAGE"))

        // In the run-time directory.
        let inHosts = try executable(scratch, "runtime/hosts/driftglass-scenehost-mirage")
        #expect(try locate().get().path == inHosts.path)

        // Next to the agent executable wins over the run-time directory.
        let beside = try executable(scratch, "bin/driftglass-scenehost-mirage")
        #expect(try locate().get().path == beside.path)

        // The environment variable wins over both.
        let named = try executable(scratch, "elsewhere/my-host")
        #expect(try locate(["DRIFTGLASS_SCENEHOST_MIRAGE": named.path]).get().path == named.path)

        // A variable that names nothing usable is an error, not a reason to look further.
        for bad in [scratch.url.appendingPathComponent("elsewhere/none").path, scratch.url.appendingPathComponent("elsewhere").path, "relative/host"] {
            guard case .failure(let failure) = locate(["DRIFTGLASS_SCENEHOST_MIRAGE": bad]) else {
                Issue.record("accepted \(bad)")
                continue
            }
            #expect(failure.code == .sceneHostMissing)
            #expect(failure.message.contains(bad))
        }

        // A file that is not executable is not a host.
        try FileManager.default.removeItem(at: beside)
        try FileManager.default.removeItem(at: inHosts)
        try scratch.write("bin/driftglass-scenehost-mirage", "not executable")
        guard case .failure = locate() else { Issue.record("a file without the executable bit was taken"); return }
    }

    @Test func theAgentBesideASymbolicLinkLooksNextToTheRealFile() throws {
        let scratch = try Scratch()
        let agent = try executable(scratch, "bundle/Helpers/driftglass-agent")
        let beside = try executable(scratch, "bundle/Helpers/driftglass-scenehost-mirage")
        let link = scratch.url.appendingPathComponent("link-to-agent")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: agent)
        let found = try SceneEngines.locateHost(SceneEngineEntry(name: "mirage"), environment: [:], agentExecutable: link,
                                                hostsDirectory: scratch.url.appendingPathComponent("none")).get()
        #expect(found.resolvingSymlinksInPath().path == beside.resolvingSymlinksInPath().path)
    }

    @Test func theBaseFilesComeFromTheLibraryOrTheVariable() throws {
        let scratch = try Scratch()
        let paths = RuntimePaths(directory: scratch.url.appendingPathComponent("rt"))
        #expect(paths.baseAssets.path == scratch.url.appendingPathComponent("rt/library/base/assets").path)

        guard case .failure(let missing) = SceneEngines.locateAssets(environment: [:], libraryAssets: paths.baseAssets) else {
            Issue.record("found assets that do not exist")
            return
        }
        #expect(missing.code == .assetsMissing)
        #expect(missing.message.contains("the Wallpaper Engine base files are not in the library yet"))
        #expect(missing.message.contains(paths.baseAssets.path))

        try FileManager.default.createDirectory(at: paths.baseAssets, withIntermediateDirectories: true)
        #expect(try SceneEngines.locateAssets(environment: [:], libraryAssets: paths.baseAssets).get().path == paths.baseAssets.path)

        let other = scratch.url.appendingPathComponent("other-assets", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        #expect(try SceneEngines.locateAssets(environment: ["DRIFTGLASS_ASSETS": other.path], libraryAssets: paths.baseAssets).get().path == other.path)

        // The variable is not a hint: when it names nothing, the library is not used instead.
        let file = try scratch.write("a-file", "x")
        for bad in [scratch.url.appendingPathComponent("nowhere").path, file.path, "relative"] {
            guard case .failure(let failure) = SceneEngines.locateAssets(environment: ["DRIFTGLASS_ASSETS": bad], libraryAssets: paths.baseAssets) else {
                Issue.record("accepted \(bad)")
                continue
            }
            #expect(failure.code == .assetsMissing)
            #expect(failure.message.contains("DRIFTGLASS_ASSETS") && failure.message.contains(bad))
        }
    }

    @Test func runTimePathsOfAScene() {
        let paths = RuntimePaths(directory: URL(fileURLWithPath: "/rt", isDirectory: true))
        #expect(paths.sceneCache(engine: "mirage").path == "/rt/cache/scenehost/mirage")
        #expect(paths.sceneStorage(itemKey: "123456").path == "/rt/storage/scene/123456")
        #expect(paths.sceneHosts.path == "/rt/hosts")
        #expect(paths.runs.path == "/rt/agent-runs.json")
    }

    @Test func theHoldThresholdIsTwentySecondsUnlessSaidOtherwise() throws {
        #expect(SceneEngines.defaultIdleSeconds == 20)
        #expect(try SceneEngines.idleSeconds(option: nil, environment: [:]).get() == 20)
        #expect(try SceneEngines.idleSeconds(option: nil, environment: [SceneEngines.idleVariable: "45"]).get() == 45)
        #expect(try SceneEngines.idleSeconds(option: 3, environment: [SceneEngines.idleVariable: "45"]).get() == 3)
        for bad in ["soon", "0", "-5", "nan", "inf"] {
            guard case .failure = SceneEngines.idleSeconds(option: nil, environment: [SceneEngines.idleVariable: bad]) else {
                Issue.record("accepted \(bad)")
                continue
            }
        }
        #expect(try AgentOptions.parse(["--scene-idle", "2.5"]).sceneIdleSeconds == 2.5)
        #expect(try AgentOptions.parse([]).sceneIdleSeconds == nil)
        #expect(throws: UsageError.self) { try AgentOptions.parse(["--scene-idle", "0"]) }
        #expect(throws: UsageError.self) { try AgentOptions.parse(["--scene-idle", "never"]) }
        #expect(throws: UsageError.self) { try AgentOptions.parse(["--scene-idle"]) }
        #expect(AgentOptions.usage.contains("--scene-idle"))
    }

    @Test func theTestHookSplitsItsArguments() {
        #expect(SceneEngines.testArguments(environment: [:]) == [])
        #expect(SceneEngines.testArguments(environment: [SceneEngines.testArgumentsVariable: "--fault  crash-on-load --pool 4"])
            == ["--fault", "crash-on-load", "--pool", "4"])
    }

    @Test func theSceneBlockAlwaysHasTheFieldsOfTheContract() throws {
        let status = RendererStatus(kind: "scene", scene: SceneStatus(engine: "mirage", width: 2560, height: 1664, frameRate: 30,
                                                                      idleSeconds: 20, itemKey: "k"))
        let data = try JSONEncoder().encode(status)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let scene = try #require(object["scene"] as? [String: Any])
        for key in ["engine", "engineVersion", "hostPid", "frames", "fps", "gpuMs", "footprintBytes", "issues", "unresolved"] {
            #expect(scene[key] != nil, "\(key) is missing")
        }
        // No host: 0, not absent, so a client that reads a number finds one.
        #expect(scene["hostPid"] as? Int == 0)
        #expect(scene["footprintBytes"] as? Int == 0)
        #expect(scene["host"] as? String == "starting")
        #expect(try JSONDecoder().decode(RendererStatus.self, from: data) == status)
        // A status written before scenes existed still decodes.
        let old = try JSONDecoder().decode(RendererStatus.self, from: Data(#"{"kind":"video","health":"ok","notes":[],"processes":[]}"#.utf8))
        #expect(old.scene == nil)
    }
}

@Suite("Restore guard")
struct RestoreGuardTests {
    private func history(_ runs: (clean: Bool, outlived: Bool)...) -> RunHistory {
        var history = RunHistory()
        for (index, run) in runs.enumerated() {
            history.begin(pid: Int32(100 + index), at: Date(timeIntervalSince1970: 1_000 + Double(index) * 15))
            history.markCurrent(pid: Int32(100 + index), endedCleanly: run.clean, outlivedWindow: run.outlived)
        }
        return history
    }

    @Test func twoAbnormalEndsInARowWithinAMinuteSkipTheRestore() throws {
        #expect(RestoreGuard.window == 60 && RestoreGuard.limit == 2)
        let reason = try #require(RestoreGuard.reasonToSkip(history((false, false), (false, false))))
        #expect(reason.contains("ended abnormally 2 times in a row within 60 s"))
        #expect(reason.contains("not restored"))
        // Older runs do not matter.
        #expect(RestoreGuard.reasonToSkip(history((true, true), (false, false), (false, false))) != nil)
    }

    @Test func anythingLessRestores() {
        #expect(RestoreGuard.reasonToSkip(RunHistory()) == nil)
        #expect(RestoreGuard.reasonToSkip(history((false, false))) == nil, "one abnormal end")
        #expect(RestoreGuard.reasonToSkip(history((false, false), (true, false))) == nil, "the last run was asked to stop")
        #expect(RestoreGuard.reasonToSkip(history((true, false), (false, false))) == nil, "only the last one was abnormal")
        #expect(RestoreGuard.reasonToSkip(history((false, false), (false, true))) == nil, "the last run lasted longer than a minute")
        #expect(RestoreGuard.reasonToSkip(history((false, true), (false, false))) == nil)
        #expect(RestoreGuard.reasonToSkip(history((false, false), (false, false), (true, false))) == nil)
    }

    @Test func theRunThatSkippedCountsLikeAnyOther() {
        // Two crashes, a start that did not restore and was then killed too: still two in a row.
        var runs = history((false, false), (false, false))
        runs.begin(pid: 500, restoreSkipped: true)
        #expect(runs.runs.last?.restoreSkipped == true)
        #expect(RestoreGuard.reasonToSkip(runs) != nil)
        // The same start, having lasted its minute: the next one restores again.
        runs.markCurrent(pid: 500, outlivedWindow: true)
        #expect(RestoreGuard.reasonToSkip(runs) == nil)
    }

    @Test func marksOnlyReachTheRunOfThisProcess() {
        var runs = history((false, false))
        runs.markCurrent(pid: 999, endedCleanly: true)
        #expect(runs.runs.last?.endedCleanly == false)
        runs.markCurrent(pid: 100, endedCleanly: true)
        #expect(runs.runs.last?.endedCleanly == true)
        #expect(runs.runs.last?.outlivedWindow == false)
    }

    @Test func theHistoryIsKeptShortAndSurvivesTheFile() throws {
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent("agent-runs.json")
        #expect(RunHistory.load(from: file) == RunHistory(), "no file is an empty history")
        var runs = RunHistory()
        for index in 0..<12 { runs.begin(pid: Int32(index), at: Date(timeIntervalSince1970: Double(index))) }
        #expect(runs.runs.count == RunHistory.kept)
        #expect(runs.runs.first?.pid == 4 && runs.runs.last?.pid == 11)
        try runs.save(to: file)
        #expect(RunHistory.load(from: file) == runs)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        // A damaged file must never keep the agent from starting or from restoring.
        try Data("{ not json".utf8).write(to: file)
        #expect(RunHistory.load(from: file) == RunHistory())
    }
}
