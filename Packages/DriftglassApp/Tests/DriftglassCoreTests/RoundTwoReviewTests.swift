import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// The review of round 2 of increment 11: one test per finding that was fixed. The model against
// the fake agent and a real library in a sandbox; no network, no agent process, nothing on screen.

private let roundTwoAgent = ["video", "web", "scene", "set-properties", "mute", "error-codes", "options", "playlist", "rules", "audio", "playlist-modes",
                             "playback-rules", "quality", "stop-play", "catalogue", "snapshot"]

@MainActor
private func reviewStarted(_ capabilities: [String] = roundTwoAgent) async throws -> ModelFixture {
    let fixture = try ModelFixture(agentRunning: true)
    fixture.agent.capabilities = capabilities
    fixture.agent.refused = [:]
    fixture.agent.increment6Options = true
    fixture.agent.roundTwoOptions = true
    fixture.agent.clarified = true
    await fixture.model.start(startAgent: false)
    return fixture
}

private func sent(_ fixture: ModelFixture, named name: String) -> [[String: Any]] {
    fixture.agent.lines.compactMap { line in
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], object["request"] as? String == name else { return nil }
        return object
    }
}

@Suite @MainActor struct RoundTwoReviewTests {
    /// Finding 1 (high): «ОК» of «Безопасный запуск» sends `restore` even when the change of
    /// «Защита от сбоев» is refused, and says the refusal on its own.
    @Test func safeStartOKRestoresEvenWhenTheBoxCannotBeChanged() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = roundTwoAgent
        fixture.agent.restoreSkipped = "two abnormal ends in a row"
        fixture.agent.restorable = fixture.folder("100")
        fixture.agent.refusedRequests["set-rules"] = (error: "busy", code: "internal")
        let model = fixture.model
        await model.start(startAgent: false)
        let question = try #require(model.safeStart)
        #expect(question.offersProtection && question.protect)
        await model.perform(.safeStartAnswer(restore: true, protect: false)).value
        #expect(fixture.agent.restores == 1 && model.displays.first?.wallpaper?.source == fixture.folder("100"))
        #expect(sent(fixture, named: "set-rules").count == 1 && model.safeStart == nil)
        let text = model.message?.text ?? ""
        #expect(model.message?.isError == true && text.hasPrefix(Text.safeStartRestored) && text.contains("«Защита от сбоев» не изменена"), "\(text)")
    }

    /// Finding 2 (high), «День недели»: the captions are laid out over the entries that are
    /// sent; an entry without files says «пропускается».
    @Test func weekdayCaptionsFollowWhatIsSent() async throws {
        let fixture = try await reviewStarted()
        defer { fixture.sandbox.remove() }
        try fixture.world.want("555", title: "Не здесь")
        let model = fixture.model
        await model.reloadLibrary(report: false)
        await model.perform(.stripToggle(keys: ["100"])).value
        await model.perform(.stripAdd(keys: ["555"], at: nil)).value
        await model.perform(.stripAdd(keys: ["300"], at: nil)).value
        #expect(model.strip?.entries.map(\.key) == ["100", "555", "300"])
        var options = try #require(model.stripSettingsView).options
        options.mode = .weekday
        await model.perform(.stripConfigure(options, truncate: false)).value
        let captions = model.stripView(selection: []).thumbs.map { $0.caption ?? "-" }
        #expect(captions == ["Пн–Ср", "пропускается", "Чт–Вс"], "\(captions)")
        let items = fixture.agent.playlistObject?["items"] as? [[String: Any]] ?? []
        let days = items.compactMap { $0["key"] as? String }.compactMap(PlaylistKey.parts)
        #expect(days.filter { $0.item == "100" }.compactMap { $0.day } == [0, 1, 2] && days.filter { $0.item == "300" }.compactMap { $0.day } == [3, 4, 5, 6])
    }

    /// Finding 2, «Время суток»: the marker of an entry that is left out is not sent, so the
    /// caption of the next entry that plays takes that part of the day too.
    @Test func dayTimeCaptionsFollowWhatIsSent() async throws {
        let fixture = try await reviewStarted()
        defer { fixture.sandbox.remove() }
        try fixture.world.want("555", title: "Не здесь")
        let model = fixture.model
        await model.reloadLibrary(report: false)
        await model.perform(.stripToggle(keys: ["100"])).value
        await model.perform(.stripAdd(keys: ["555"], at: nil)).value
        await model.perform(.stripAdd(keys: ["300"], at: nil)).value
        var options = try #require(model.stripSettingsView).options
        options.mode = .daytime
        await model.perform(.stripConfigure(options, truncate: false)).value
        let ids = try #require(model.strip).entries.map(\.entryID)
        await model.perform(.stripEntryDayEnd(ids[0], dayEnd: 0.25)).value
        await model.perform(.stripEntryDayEnd(ids[1], dayEnd: 0.5)).value
        let captions = model.stripView(selection: []).thumbs.map { $0.caption ?? "-" }
        #expect(captions == ["00:00–06:00", "пропускается", "06:00–24:00"], "\(captions)")
        let items = fixture.agent.playlistObject?["items"] as? [[String: Any]] ?? []
        #expect(items.count == 2 && items[0]["dayEnd"] as? Double == 0.25 && items[1]["dayEnd"] == nil)
    }

    /// Finding 3 (medium): «Отмена» of «Настройки» pressed while a change is still on its way
    /// takes that change back too.
    @Test func cancelWaitsForAChangeStillInFlight() async throws {
        let fixture = try await reviewStarted()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.settingsOpened).value
        let opened = model.snapshot?.rules?.value(of: .whenFullscreen)
        #expect(opened == .string("pause"))
        let change = model.perform(.setEngineSetting(.whenFullscreen, value: .string("stop")))
        let cancel = model.perform(.settingsCancelled)
        await change.value
        await cancel.value
        await model.refresh(includeJob: false)
        #expect(model.snapshot?.rules?.value(of: .whenFullscreen) == opened && model.settingsBaseline == nil)
        let rules = sent(fixture, named: "set-rules").compactMap { $0["rules"] as? [String: String] }
        #expect(rules == [["whenFullscreen": "stop"], ["whenFullscreen": "pause"]], "\(rules)")
        // A quality button followed at once by «Отмена» the same way.
        await model.perform(.settingsOpened).value
        let msaa = model.snapshot?.rules?.value(of: .msaa)
        let ultra = model.perform(.applyQualityPreset(.ultra))
        let back = model.perform(.settingsCancelled)
        await ultra.value
        await back.value
        await model.refresh(includeJob: false)
        #expect(model.snapshot?.rules?.value(of: .msaa) == msaa)
    }

    /// Finding 4 (medium): the check box of a tile acts by its own new state. In a mixed
    /// selection, unticking a ticked tile takes the wallpapers out; ticking an unticked one puts
    /// the missing ones in.
    @Test func theTileCheckBoxAppliesItsNewStateToTheSelection() async throws {
        let fixture = try await reviewStarted()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.stripToggle(keys: ["100"])).value
        let untick = model.stripCheckAction(clicked: "100", selection: ["100", "300"])
        if case .stripCheck(let keys, let on) = untick {
            #expect(keys == ["100", "300"] && !on)
        } else {
            Issue.record("not a check box action: \(untick)")
        }
        await model.perform(untick).value
        #expect(model.strip?.entries.isEmpty == true && !model.stripHolds("100") && !model.stripHolds("300"))
        await model.perform(.stripToggle(keys: ["100"])).value
        // The unticked tile 300 in the same selection: on, so only 300 goes in.
        await model.perform(model.stripCheckAction(clicked: "300", selection: ["100", "300"])).value
        #expect(model.strip?.entries.map(\.key) == ["100", "300"])
        // A tile outside the selection acts alone.
        await model.perform(model.stripCheckAction(clicked: "100", selection: ["300"])).value
        #expect(model.strip?.entries.map(\.key) == ["300"])
    }

    /// Finding 5 (medium): a reload of the grid for a filter, an order or a page does not
    /// resolve every saved playlist again for `agent-catalog.json`; a change of a saved
    /// playlist does.
    @Test func theCatalogueIsBuiltOnlyWhenItsInputsChange() async throws {
        let fixture = try await reviewStarted()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.apply(itemID: "100", display: nil)).value
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        await model.perform(.stripSave("Утро")).value
        await model.waitUntilIdle()
        await model.writeCatalogue()
        let built = model.catalogueBuilds
        let written = try Data(contentsOf: fixture.sandbox.paths.agentCatalogue)
        #expect(built >= 1)
        await model.perform(.installedDescending(true)).value
        await model.perform(.installedSort("filesize")).value
        await model.perform(.installedDescending(false)).value
        await model.waitUntilIdle()
        await model.writeCatalogue()
        #expect(model.catalogueBuilds == built)
        // The saved playlist changes: the file is made again.
        await model.perform(.stripToggle(keys: ["200"])).value
        await model.perform(.stripSave("Утро")).value
        await model.waitUntilIdle()
        await model.writeCatalogue()
        #expect(model.catalogueBuilds > built)
        let again = try Data(contentsOf: fixture.sandbox.paths.agentCatalogue)
        #expect(again != written)
        let object = try #require((try JSONSerialization.jsonObject(with: again)) as? [String: Any])
        let items = ((object["playlists"] as? [[String: Any]])?.first?["playlist"] as? [String: Any])?["items"] as? [[String: Any]]
        #expect(items?.count == 3)
    }

    /// Finding 6 (medium): «Удалить обои» of «Мониторы» takes the wallpaper off and keeps the
    /// display's playlist; a later change of the strip plays it again.
    @Test func removingTheWallpaperKeepsTheDisplaysPlaylist() async throws {
        let fixture = try await reviewStarted()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        let ids = try #require(model.strip).entries.map(\.entryID)
        await model.perform(.removeWallpaper(display: 1)).value
        #expect(model.displays.first?.wallpaper == nil && model.displays.first?.playlist == nil)
        #expect(model.strip?.exists == true && model.strip?.entries.map(\.entryID) == ids)
        #expect(try fixture.world.service.store().keys(in: .display(model.strip?.display ?? "")) == ["100", "300"])
        await model.perform(.stripPlayEntry(ids[1])).value
        #expect(model.displays.first?.playsStrip == true)
    }

    /// Finding 7 (low): what «Поделиться пресетом» says about a text it cannot read, and about
    /// the values it skipped, is Russian.
    @Test func presetReadingIsSaidInRussian() {
        for text in ["{ not json", "not a preset"] {
            guard case .failure(let failure) = LibraryService.readPreset(text, declared: nil) else {
                Issue.record("read: \(text)")
                continue
            }
            let words = Text.sharedPresetNotRead(Text.failure(failure))
            #expect(words.hasPrefix("Текст пресета не прочитан: это не JSON и не Base64 с JSON"), "\(words)")
        }
        #expect(Text.presetReadError(.tooDeep).contains("вложенность") && Text.presetReadError(.tooManyValues(9000)).contains("слишком много"))
        guard case .success(let pasted) = LibraryService.readPreset(#"{"alignment": 4, "rate": 900, "wec_e": "x", "volume": 20}"#, declared: nil) else {
            Issue.record("a flat preset was not read")
            return
        }
        #expect(pasted.skipped.count == 3)
        let said = Text.sharedPresetSkipped(pasted.skipped)
        let english = ["the ", " must ", " is not ", "named", "carried"]
        #expect(!english.contains { said.contains($0) }, "\(said)")
        #expect(said.contains("rate: скорость должна быть от 10 до 400 %") && said.contains("wec_e: значение не является переключателем"))
        #expect(Text.presetSkipReason("something LibraryKit says one day") == "значение не принято")
    }

    /// Finding 8 (low): «Копировать» copies what the field holds, not the values in force.
    @Test func copyTakesTheTextOfTheDialog() async throws {
        let fixture = try await reviewStarted()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.sharePreset(itemID: "100")).value
        let shown = try #require(model.sharedPreset).json
        let edited = #"{"volume": 15}"#
        await model.perform(.copySharedPreset(itemID: "100", text: edited)).value
        let copied = try #require(fixture.recorder.copied.last)
        #expect(Data(base64Encoded: copied).map { String(decoding: $0, as: UTF8.self) } == edited && copied != LibraryService.base64(shown))
        // Base64 already: copied as it is.
        let encoded = LibraryService.base64(#"{"volume": 40}"#)
        await model.perform(.copySharedPreset(itemID: "100", text: "  \(encoded)\n")).value
        #expect(fixture.recorder.copied.last == encoded)
        // A text that cannot be read is refused and the clipboard keeps what it had.
        let count = fixture.recorder.copied.count
        await model.perform(.copySharedPreset(itemID: "100", text: "{ not json")).value
        #expect(fixture.recorder.copied.count == count && model.message?.isError == true)
        #expect(model.message?.text.hasPrefix("Текст пресета не прочитан") == true)
    }

    /// Missing from the contract, «belongs to the target display»: with several displays and
    /// «Все мониторы» the strip is the main display's, and only that display is sent it.
    @Test func withSeveralDisplaysTheStripPlaysOnlyOnItsDisplay() async throws {
        let fixture = try await reviewStarted()
        defer { fixture.sandbox.remove() }
        var second = DisplayInfo(id: 2, name: "Дисплей 2", pointWidth: 1920, pointHeight: 1080, playing: false, pauseReasons: [], wallpaper: nil, error: nil)
        second.frame = DisplayFrame(x: 1470, y: 0, width: 1920, height: 1080)
        fixture.agent.otherDisplays = [second]
        let model = fixture.model
        await model.refresh(includeJob: false)
        await model.perform(.setTargetDisplay(nil)).value
        #expect(model.displays.count == 2 && model.targetDisplay == nil && model.targetHeader == Text.targetHeaderAll)
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        let request = try #require(sent(fixture, named: "set-playlist").last)
        #expect(request["display"] as? Int == 1, "\(request["display"] ?? "every display")")
    }
}
