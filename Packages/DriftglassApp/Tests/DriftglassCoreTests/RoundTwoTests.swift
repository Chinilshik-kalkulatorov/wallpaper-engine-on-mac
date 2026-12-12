import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// Increment 11, round 2: the window and the settings as Wallpaper Engine. The model against the
// fake agent (with the capabilities of the round where a test lists them) and a real library in
// a sandbox. No network, no agent process, nothing on screen.

/// The capabilities of an agent of round 2.
private let roundTwo = ["video", "web", "scene", "set-properties", "mute", "error-codes", "options", "playlist", "rules", "audio", "playlist-modes",
                        "playback-rules", "quality", "stop-play", "catalogue", "snapshot"]

@MainActor
private func started(_ capabilities: [String] = roundTwo, running: Bool = true) async throws -> ModelFixture {
    let fixture = try ModelFixture(agentRunning: running)
    fixture.agent.capabilities = capabilities
    fixture.agent.refused = [:]
    fixture.agent.increment6Options = true
    fixture.agent.roundTwoOptions = true
    fixture.agent.clarified = true
    await fixture.model.start(startAgent: false)
    return fixture
}

private func requests(_ fixture: ModelFixture, named name: String) -> [[String: Any]] {
    fixture.agent.lines.compactMap { line in
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], object["request"] as? String == name else { return nil }
        return object
    }
}

@Suite struct RoundTwoShapeTests {
    @Test func theNewRequestsAreTheContractsShapes() {
        #expect(AgentRequest.stopPlayback(display: 3).line == #"{"display":3,"request":"stop-playback"}"#)
        #expect(AgentRequest.play(display: nil).line == #"{"request":"play"}"#)
        #expect(AgentRequest.restore.line == #"{"request":"restore"}"#)
        // A `play` may load a wallpaper again and a `set-rules` may reload a scene: both get the long wait.
        #expect(AgentRequest.play(display: nil).defaultTimeout > 60 && AgentRequest.restore.defaultTimeout > 60)
    }

    @Test func aStatusOfRoundTwoIsRead() throws {
        let line = #"{"ok":true,"state":{"version":2,"pid":7,"capabilities":["rules","playback-rules","quality","stop-play","catalogue","playlist","playlist-modes"],"windowAppOpen":true,"catalogue":{"file":"ok","playlists":2,"recent":3},"rules":{"onBattery":"stop","lowPowerMode":"keep","fps":30,"sceneScale":1,"pauseWhenCovered":true,"whenFocused":"mute","whenCovered":"stop","whenFullscreen":"pause","whenDisplayAsleep":"stop","audioOutput":false,"audioGain":80,"audioThreshold":0.5,"safeMode":true,"msaa":"x4","postprocessing":"ultra","shadows":"high","volumetrics":"low","reflection":false,"textureResolution":"half","whenOtherAudio":"loud"},"displays":[{"id":1,"name":"D","playing":false,"pauseReasons":["stopped"],"wallpaper":{"source":"/x","kind":"video","title":"t","muted":false,"stopped":"user","mutedByRule":true,"playlistKey":"100#e7","options":{"audio":false,"position":20,"panX":10,"panY":90,"zoom":150,"scaling":"free"}},"playlist":{"name":"","count":2,"index":1,"key":"100#e7","mode":"daytime","canStep":false}}]}}"#
        let state = try #require(try AgentReply.parse(line: line).state)
        let rules = try #require(state.rules)
        #expect(rules.value(of: .onBattery) == .string("stop") && rules.value(of: .whenFocused) == .string("mute"))
        #expect(rules.value(of: .whenCovered) == .string("stop") && rules.value(of: .whenDisplayAsleep) == .string("stop"))
        #expect(rules.value(of: .audioOutput) == .bool(false) && rules.value(of: .audioGain) == .number(80) && rules.value(of: .audioThreshold) == .number(0.5))
        #expect(rules.value(of: .msaa) == .string("x4") && rules.value(of: .postprocessing) == .string("ultra") && rules.value(of: .reflection) == .bool(false))
        #expect(rules.value(of: .textureResolution) == .string("half") && rules.value(of: .shadows) == .string("high"))
        // A word the rule does not take is not a value.
        #expect(rules.value(of: .whenOtherAudio) == nil)
        #expect(state.windowAppOpen == true && state.catalogue == CatalogueStatus(file: "ok", playlists: 2, recent: 3))
        let display = try #require(state.displays.first)
        #expect(display.isStopped && display.wallpaper?.stopped == "user" && display.wallpaper?.mutedByRule == true)
        #expect(display.playsStrip && display.playlist?.canStep == false)
        let options = try #require(display.wallpaper?.options)
        #expect(options.audio == false && options.position == 20 && options.panX == 10 && options.panY == 90 && options.zoom == 150 && options.scaling == "free")
    }

    @Test func aSettingTakesOnlyWhatTheAgentTakes() {
        #expect(EngineSetting.whenFocused.accepted(.string("stop")) == nil)
        #expect(EngineSetting.whenCovered.accepted(.string("stop")) == .string("stop"))
        #expect(EngineSetting.whenDisplayAsleep.accepted(.string("run")) == nil)
        #expect(EngineSetting.onBattery.accepted(.string("stop"), playbackRules: false) == nil)
        #expect(EngineSetting.onBattery.accepted(.string("stop"), playbackRules: true) == .string("stop"))
        #expect(EngineSetting.audioGain.accepted(.number(250)) == .number(200) && EngineSetting.audioGain.accepted(.number(49.6)) == .number(50))
        #expect(EngineSetting.audioThreshold.accepted(.number(0.44)) == .number(0.4))
        #expect(EngineSetting.msaa.accepted(.string("x16")) == nil && EngineSetting.reflection.accepted(.string("yes")) == nil)
        // The four buttons of «Качество» write Wallpaper Engine's values.
        let medium = Dictionary(uniqueKeysWithValues: QualityPreset.medium.values.map { ($0.setting, $0.value) })
        #expect(medium[.fps] == .number(15) && medium[.msaa] == .string("none") && medium[.postprocessing] == .string("enabled") && medium[.shadows] == .string("medium"))
        let ultra = Dictionary(uniqueKeysWithValues: QualityPreset.ultra.values.map { ($0.setting, $0.value) })
        #expect(ultra[.fps] == .number(30) && ultra[.msaa] == .string("x2") && ultra[.postprocessing] == .string("ultra") && ultra.count == 7)
    }

    @Test func theKeyOfAStripEntryNamesItsWallpaperAndItsPlace() {
        let key = PlaylistKey.entry(item: "2100#e4", entryID: 17)
        #expect(PlaylistKey.parts(key)?.item == "2100#e4" && PlaylistKey.parts(key)?.entryID == 17 && PlaylistKey.parts(key)?.day == nil)
        let weekday = PlaylistKey.entry(item: "55", entryID: 3, day: 6)
        #expect(weekday == "55#e3@d6" && PlaylistKey.parts(weekday)?.day == 6 && PlaylistKey.item(of: weekday) == "55")
        // A key of a saved playlist of before is the plain item key.
        #expect(!PlaylistKey.isStripKey("3100") && PlaylistKey.item(of: "3100") == "3100" && !PlaylistKey.isStripKey("a#ex") && !PlaylistKey.isStripKey(nil))
    }

    @Test func theImageFilterListsWallpaperEnginesNumberedEntriesFirst() {
        let entries = WEImageFilters.numbered
        #expect(entries.count == 25 && entries[0].russianName == "Яркий контраст" && entries[24].russianName == "Ретроигры")
        let tables = [ColourTable(stem: "zz_own", name: "Zz own"), ColourTable(stem: entries[2].stem, name: "c"), ColourTable(stem: entries[0].stem, name: "a")]
        let choices = AppModel.filterChoices(tables)
        #expect(choices.map(\.label) == ["Нет", "1 Яркий контраст", "3 \(entries[2].russianName)", "Zz own"])
        #expect(choices.map(\.value) == [.string(""), .string(entries[0].stem), .string(entries[2].stem), .string("zz_own")])
    }

    @Test func theWordsAreWallpaperEngines() {
        #expect(OptionValues.scalings.map(Text.scalingName) == ["Заполнить", "Заполнение", "Центр", "Растянуть", "Свободный"])
        #expect(Text.optionLabel(.audio) == "Запись звука" && Text.optionLabel(.position) == "Позиция" && Text.optionLabel(.zoom) == "Увеличить")
        #expect(InstalledFilter.Sort.allCases.map { Text.installedSortName($0.rawValue) }
            == ["Имя", "Рейтинг", "Избранное", "Размер файла", "Дата подписки", "Последнее обновление"])
        #expect(Text.installedFiltersCounted(shown: 3, total: 12) == "Фильтры (3 из 12)")
        #expect([PlaylistOptions.Mode.logon, .timer, .daytime, .weekday, .manual].map(Text.stripModeName)
            == ["При входе в систему", "По таймеру", "Время суток", "День недели", "Никогда"])
        #expect(Text.settingLabel(.whenFullscreen) == "Другое приложение в полный экран:" && Text.settingChoice(.whenCovered, "stop") == "Остановить (освободить память)")
        #expect(QualityPreset.allCases.map(Text.qualityPresetName) == ["Низкое", "Среднее", "Высокое", "Ультра"])
        #expect(Text.stripTitle(count: 0, name: "") == "Плейлист" && Text.stripTitle(count: 3, name: "") == "Плейлист — (3)")
        #expect(Text.dayTimeSpan(startMinute: 480, endMinute: 1440) == "08:00–24:00" && Text.weekdaySpan(0...2) == "Пн–Ср" && Text.weekdaySpan(3...3) == "Чт")
    }
}

@Suite @MainActor struct InstalledTabTests {
    @Test func aRefusedRenameKeepsThePlaceShown() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.createPlaylist("Море", adding: ["100"])).value
        await model.perform(.createPlaylist("Ночь", adding: ["200"])).value
        var filter = model.filter
        filter.place = .playlist("Море")
        model.setFilter(filter)
        await model.waitUntilIdle()
        #expect(model.items.map(\.id) == ["100"])
        // Review fix: a name another playlist has is refused, and «Море» stays the place.
        await model.perform(.renamePlaylist("Море", to: "ночь")).value
        await model.waitUntilIdle()
        #expect(model.message?.isError == true && model.filter.place == .playlist("Море") && model.items.map(\.id) == ["100"], "\(model.message?.text ?? "")")
        // A wallpaper removed meanwhile does not stop the others from going into a playlist.
        await model.perform(.addToPlaylist("Ночь", keys: ["no-such-wallpaper", "300"])).value
        await model.waitUntilIdle()
        #expect(model.playlist(named: "Ночь")?.keys == ["200", "300"] && model.message?.isError == false, "\(model.message?.text ?? "")")
    }

    @Test func aPlaylistIsAPlaceAndItsWallpapersLeaveTheMainOne() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        #expect(model.filter.place == .main && model.items.count == 3)
        // 1.1.1 touch-up (the owner's word): put into a playlist, a wallpaper leaves «Главная».
        await model.perform(.createPlaylist("Море", adding: ["100", "200"])).value
        await model.waitUntilIdle()
        #expect(model.items.map(\.id) == ["300"])
        var filter = model.filter
        filter.place = .playlist("Море")
        model.setFilter(filter)
        await model.waitUntilIdle()
        #expect(Set(model.items.map(\.id)) == ["100", "200"] && model.installed.page == 1)
        // In two playlists at once; out of one, still out of «Главная» while in the other.
        await model.perform(.createPlaylist("Ночь", adding: ["100"])).value
        await model.perform(.removeFromPlaylist("Море", keys: ["100"])).value
        await model.waitUntilIdle()
        #expect(model.items.map(\.id) == ["200"])
        // Renamed, it stays the place; deleted, «Главная» again with its wallpapers back.
        await model.perform(.renamePlaylist("Море", to: "Океан")).value
        await model.waitUntilIdle()
        #expect(model.filter.place == .playlist("Океан") && model.items.map(\.id) == ["200"])
        await model.perform(.deletePlaylist("Океан")).value
        await model.waitUntilIdle()
        #expect(model.filter.place == .main && Set(model.items.map(\.id)) == ["200", "300"])
        filter = model.filter
        filter.place = .all
        model.setFilter(filter)
        await model.waitUntilIdle()
        #expect(model.items.count == 3)
    }

    @Test func theGridIsAPageOfTheFilterColumnAndSaysHowMuchItHides() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        #expect(model.items.map(\.id) == ["300", "200", "100"] || Set(model.items.map(\.id)) == ["100", "200", "300"])
        #expect(model.installed.totalCount == 3 && model.installed.filteredCount == 3 && !model.installed.isFiltering)
        #expect(model.installedFilterButtonTitle == "Фильтры")
        // The column in Wallpaper Engine's order, with our own group last.
        let titles = model.installedFilterPanel.sections.map(\.title)
        var order: [String] = []
        for title in titles where order.last != title { order.append(title) }
        // 1.1.1 touch-up: the words of Wallpaper Engine's Russian panel.
        #expect(order == ["Показать только", "Тип", "Обои / Пресет", "Возрастной рейтинг", "Разрешение экрана", "Источник", "Жанр", "Загруженные / Не загруженные"])
        #expect(model.installedFilterPanel.sections.first?.boxes.map(\.title) == ["Рекомендованные", "Избранные", "Реагирующие на звук", "Настраиваемые"])
        // «Видео» off: only the scene stays, and the button counts.
        model.workshopSaveDelay = 0.05
        await model.perform(.installedFilterBox(group: "typetags", tag: "Video", on: false)).value
        #expect(model.items.map(\.id) == ["200"] && model.installed.isFiltering)
        #expect(model.installedFilterButtonTitle == "Фильтры" && model.installedFilterButtonTip == "Фильтры (1 из 3)")
        // Stored a moment after the change, in Wallpaper Engine's own object.
        await model.waitUntilIdle()
        #expect(!model.installedFilterUnsaved)
        let stored = try fixture.world.service.store().installedFilter()
        #expect(stored.typetags["Video"] == false && stored.typetags["Scene"] == true)
        // «Сбросить фильтры» shows everything again.
        await model.perform(.installedResetFilters).value
        #expect(model.items.count == 3 && !model.installed.isFiltering)
    }

    @Test func theOrdersHaveADirectionAndTheRatingNeedsAScore() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // By name, as a Russian interface orders names.
        let byName = model.items.map(\.title)
        await model.perform(.installedDescending(true)).value
        #expect(model.items.map(\.title) == byName.reversed() && model.installed.filter.descending)
        await model.perform(.installedDescending(false)).value
        _ = try fixture.world.service.setFavourite(keys: ["300"], true)
        await model.perform(.installedSort("favorite")).value
        #expect(model.items.first?.id == "300" && model.installed.filter.sort == .favorite)
        // No wallpaper has a score: «Рейтинг» is shown disabled and cannot be chosen.
        let rating = try #require(model.installedSortChoices.first { $0.name == "rating" })
        #expect(!rating.enabled && rating.tip == Text.installedRatingUnknown && model.installedSortChoices.count == 6)
        await model.perform(.installedSort("rating")).value
        #expect(model.installed.filter.sort == .favorite)
        // «Избранные» of «Показать только» is a filter of the moment.
        await model.perform(.installedShowOnly(tag: InstalledFilterPanel.favouritesTag, on: true)).value
        #expect(model.items.map(\.id) == ["300"] && model.installedFilterButtonTitle == "Фильтры" && model.installedFilterButtonTip == "Фильтры (1 из 3)")
        await model.perform(.installedShowOnly(tag: InstalledFilterPanel.favouritesTag, on: false)).value
        #expect(model.items.count == 3)
    }

    @Test func pagesAndTileSizesAreKept() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        var paths: [String] = []
        for index in 0..<52 { paths.append(try fixture.world.personalItem("more/p\(index)", title: String(format: "Доп %02d", index)).path) }
        _ = fixture.world.service.importPaths(paths)
        let model = fixture.model
        await model.start(startAgent: false)
        #expect(model.items.count == 55 && model.installed.pageCount == 1 && model.installed.perPage == 100)
        await model.perform(.installedPerPage(50)).value
        #expect(model.items.count == 50 && model.installed.pageCount == 2 && model.installed.page == 1 && model.installed.filteredCount == 55)
        let first = model.items.map(\.id)
        await model.perform(.installedPage(2)).value
        #expect(model.items.count == 5 && model.installed.page == 2 && Set(model.items.map(\.id)).isDisjoint(with: first))
        // A page past the end is the last page.
        await model.perform(.installedPage(9)).value
        #expect(model.installed.page == 2)
        await model.perform(.installedTileSize("large")).value
        #expect(model.installed.tileSize == .large)
        // Both are kept in the library, where Wallpaper Engine's names say what they are.
        let store = try fixture.world.service.store()
        #expect(try store.resultsPerPage() == 50 && store.tileSize() == .large)
        await model.perform(.installedPerPage(75)).value
        #expect(model.installed.perPage == 50)
        // The search field begins on the first page again.
        var filter = model.filter
        filter.text = "Доп 51"
        model.setFilter(filter)
        await model.waitUntilIdle()
        #expect(model.installed.page == 1 && model.items.map(\.title) == ["Доп 51"] && model.installedFilterButtonTitle == "Фильтры" && model.installedFilterButtonTip == "Фильтры (1 из 55)")
    }

    @Test func showOnlyIsForgottenAtTheStartAndTheOldNarrowingStillReads() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        var stored = InstalledFilter()
        stored.utilitytags["Approved"] = 1
        stored.tags["Anime"] = false
        try fixture.world.service.store().setInstalledFilter(stored)
        await fixture.model.start(startAgent: false)
        // «Рекомендованные» would hide all three; Wallpaper Engine forgets it at every start.
        #expect(fixture.model.installed.filter.utilitytags["Approved"] != 1 && fixture.model.installed.filter.tags["Anime"] == false)
        #expect(fixture.model.items.count == 3)
        #expect(try fixture.world.service.store().installedFilter().utilitytags["Approved"] != 1)
        // A narrowing of before round 2 (a kind) is read the way it was.
        var filter = LibraryFilter()
        filter.kind = .scene
        fixture.model.setFilter(filter)
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.items.map(\.id) == ["200"] && fixture.model.installed.pageCount == 1)
    }
}

@Suite @MainActor struct PlaylistStripTests {
    private func playlistKeys(_ fixture: ModelFixture) -> [String] {
        (fixture.agent.playlistObject?["items"] as? [[String: Any]] ?? []).compactMap { $0["key"] as? String }
    }

    @Test func aNewPlaylistStartsWithWindowsDefaultsAndEveryChangeIsSentAtOnce() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        #expect(model.strip?.entries.isEmpty == true && model.stripView(selection: ["100"]).toggleTitle == "Добавить обои")
        #expect(model.stripView(selection: []).canToggle == false && model.stripView(selection: ["100"]).canToggle)
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        let strip = try #require(model.strip)
        #expect(strip.entries.map(\.key) == ["100", "300"] && strip.display == "id:1")
        // Timer, 60 minutes, random, a fade of 1.5 s.
        let list = try #require(fixture.agent.playlistObject)
        #expect(list["mode"] as? String == "timer" && list["interval"] as? Int == 3600 && list["order"] as? String == "shuffle")
        #expect(list["transition"] as? String == "fade" && list["transitionSeconds"] as? Double == 1.5 && list["name"] as? String == "")
        let ids = strip.entries.map(\.entryID)
        #expect(playlistKeys(fixture) == [PlaylistKey.entry(item: "100", entryID: ids[0]), PlaylistKey.entry(item: "300", entryID: ids[1])])
        #expect(model.stripHolds("100") && !model.stripHolds("200"))
        let view = model.stripView(selection: ["100"])
        #expect(view.title == "Плейлист — (2)" && view.toggleTitle == "Удалить обои" && view.toggleRemoves && view.canSave && view.canConfigure && view.canClear)
        #expect(view.modeLine == "По таймеру: 1 ч · случайно" && view.note == nil && view.thumbs.filter(\.isShowing).count == 1)
        // The same wallpaper again («Добавить в плейлист»): a second entry with a key of its own.
        await model.perform(.stripAdd(keys: ["100"], at: nil)).value
        #expect(model.strip?.entries.map(\.key) == ["100", "300", "100"] && Set(playlistKeys(fixture)).count == 3)
        // The check box takes every entry of the wallpaper out again.
        await model.perform(.stripToggle(keys: ["100"])).value
        #expect(model.strip?.entries.map(\.key) == ["300"] && playlistKeys(fixture).count == 1)
        #expect(requests(fixture, named: "set-playlist").count == 3)
    }

    @Test func entriesAreMovedRemovedAndCleared() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.stripToggle(keys: ["100", "200", "300"])).value
        let ids = try #require(model.strip).entries.map(\.entryID)
        await model.perform(.stripMoveEntry(ids[2], to: 0)).value
        #expect(model.strip?.entries.map(\.key) == ["300", "100", "200"])
        #expect(playlistKeys(fixture).map(PlaylistKey.item(of:)) == ["300", "100", "200"])
        await model.perform(.stripRemoveEntry(ids[1])).value
        #expect(model.strip?.entries.map(\.key) == ["300", "100"] && playlistKeys(fixture).count == 2)
        // «Очистить»: nothing is left to play; what shows stays, as a wallpaper on its own.
        let shown = try #require(model.displays.first?.wallpaper?.source)
        await model.perform(.stripClear).value
        #expect(model.strip?.entries.isEmpty == true && model.strip?.exists == true)
        #expect(model.displays.first?.playlist == nil && model.displays.first?.wallpaper?.source == shown)
        #expect(model.message?.text.hasPrefix("Плейлист монитора очищен") == true)
    }

    @Test func aPlaylistIsSavedLoadedAndDeleted() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        await model.perform(.stripSave("Вечер")).value
        #expect(model.savedPlaylistNames == ["Вечер"] && model.strip?.name == "Вечер" && model.message?.text == "Плейлист сохранён под именем «Вечер».")
        #expect(model.stripView(selection: []).title == "Плейлист «Вечер» — (2)" && model.stripView(selection: []).savedNames == ["Вечер"])
        await model.perform(.stripSave("вечер")).value
        #expect(model.message?.text == "Плейлист «вечер» перезаписан." && model.savedPlaylistNames.count == 1)
        // The display's playlist changes; the saved one is a copy and does not.
        await model.perform(.stripToggle(keys: ["200"])).value
        #expect(model.strip?.entries.count == 3)
        #expect(try fixture.world.service.store().keys(in: .saved("Вечер")) == ["100", "300"])
        await model.perform(.stripLoad("Вечер")).value
        #expect(model.strip?.entries.map(\.key) == ["100", "300"] && playlistKeys(fixture).count == 2)
        #expect(fixture.agent.playlistObject?["name"] as? String == model.strip?.name)
        await model.perform(.stripDeleteSaved("Вечер")).value
        #expect(model.savedPlaylistNames.isEmpty && model.strip?.entries.count == 2)
    }

    @Test func theModesOfRoundTwoNeedTheCapabilityAndTheWeekIsSharedAsInWallpaperEngine() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        let settings = try #require(model.stripSettingsView)
        #expect(settings.modes == [.logon, .timer, .daytime, .weekday, .manual] && settings.offersSwitches && settings.entryCount == 2)
        var options = settings.options
        options.mode = .weekday
        await model.perform(.stripConfigure(options, truncate: false)).value
        // Two wallpapers: Monday to Wednesday and Thursday to Sunday; the agent gets a day each.
        let keys = playlistKeys(fixture)
        #expect(keys.count == 7 && keys.prefix(3).allSatisfy { PlaylistKey.item(of: $0) == "100" } && keys.suffix(4).allSatisfy { PlaylistKey.item(of: $0) == "300" })
        #expect(keys.map { PlaylistKey.parts($0)?.day } == [0, 1, 2, 3, 4, 5, 6] && fixture.agent.playlistObject?["mode"] as? String == "weekday")
        #expect(model.stripView(selection: []).thumbs.map(\.caption) == ["Пн–Ср", "Чт–Вс"])
        // «Время суток»: a marker travels as `dayEnd`; the last item never carries one.
        options.mode = .daytime
        await model.perform(.stripConfigure(options, truncate: false)).value
        let first = try #require(model.strip?.entries.first?.entryID)
        await model.perform(.stripEntryDayEnd(first, dayEnd: 8.0 / 24)).value
        let items = fixture.agent.playlistObject?["items"] as? [[String: Any]] ?? []
        #expect(items.count == 2 && items[0]["dayEnd"] as? Double == 8.0 / 24 && items[1]["dayEnd"] == nil)
        #expect(model.stripView(selection: []).thumbs.map(\.caption) == ["00:00–08:00", "08:00–24:00"])
        #expect(model.stripView(selection: []).thumbs.first?.hasDayMarker == true)
        // The four switches of «По таймеру».
        options.mode = .timer
        options.changeOnVideoEnd = true
        options.beginFirst = true
        options.intro = true
        await model.perform(.stripConfigure(options, truncate: false)).value
        let list = try #require(fixture.agent.playlistObject)
        #expect(list["changeOnVideoEnd"] as? Bool == true && list["beginFirst"] as? Bool == true && list["intro"] as? Bool == true && list["changeWhilePaused"] == nil)
    }

    @Test func anAgentWithoutTheNewModesIsOfferedOnlyWhatItPlays() async throws {
        let fixture = try await started(["video", "mute", "options", "playlist", "error-codes"])
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        #expect(playlistKeys(fixture).count == 2)
        let settings = try #require(model.stripSettingsView)
        #expect(settings.modes == [.timer, .manual] && !settings.offersSwitches)
        var options = settings.options
        options.mode = .daytime
        let before = requests(fixture, named: "set-playlist").count
        await model.perform(.stripConfigure(options, truncate: false)).value
        #expect(model.message?.isError == true && model.message?.text == Text.stripNeedsPlaylistModes)
        #expect(model.strip?.options.mode == .timer && requests(fixture, named: "set-playlist").count == before)
    }

    @Test func aClickOnAWallpaperOfThePlaylistPlaysThePlaylistFromIt() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        let entries = try #require(model.strip).entries
        // The tile of «Stock» is clicked: no `set`, the playlist goes on from that entry.
        model.tileClicked("300")
        await model.waitUntilIdle()
        #expect(requests(fixture, named: "set").isEmpty)
        #expect(fixture.agent.playlistObject?["start"] as? Int == 1 && model.displays.first?.wallpaper?.source == fixture.folder("300"))
        #expect(model.stripView(selection: []).thumbs.first { $0.isShowing }?.entryID == entries[1].entryID)
        // What shows out of the playlist is not started over by a second click.
        let sent = requests(fixture, named: "set-playlist").count
        model.tileClicked("300")
        await model.waitUntilIdle()
        #expect(requests(fixture, named: "set-playlist").count == sent)
        // A wallpaper outside the playlist is shown on its own; the strip says so.
        model.tileClicked("200")
        await model.waitUntilIdle()
        #expect(requests(fixture, named: "set").count == 1 && model.displays.first?.playlist == nil)
        #expect(model.stripView(selection: []).note == Text.stripNotPlaying)
        // A click on a thumbnail brings the playlist back.
        await model.perform(.stripPlayEntry(entries[0].entryID)).value
        #expect(model.displays.first?.playsStrip == true && model.displays.first?.wallpaper?.source == fixture.folder("100"))
    }

    @Test func aChangedWallpaperOfThePlaylistAndTheAgentsMenuKeepBothSidesInStep() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        // The sound of a wallpaper that does not show is changed in the window: the display's
        // playlist is handed over again with it, and nothing starts over.
        let before = requests(fixture, named: "set-playlist").count
        await model.perform(.setItemSound(itemID: "300", on: true)).value
        let sent = requests(fixture, named: "set-playlist")
        #expect(sent.count == before + 1)
        let items = (sent.last?["playlist"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        #expect(items.count == 2 && items[1]["muted"] as? Bool == false && (sent.last?["playlist"] as? [String: Any])?["start"] == nil)
        // The agent's own menu changes the sound of what shows: the library follows it.
        #expect(try fixture.world.service.savedSettings(key: "100").soundOn == nil)
        fixture.agent.menuSound(on: true)
        await model.poll(includeJob: false)
        #expect(try fixture.world.service.savedSettings(key: "100").soundOn == true)
        // «Удалить обои» of «Мониторы»: the wallpaper goes; the display's playlist stays in the
        // library (review of round 2: nothing he built is deleted without a question).
        await model.perform(.removeWallpaper(display: 1)).value
        #expect(model.strip?.entries.map(\.key) == ["100", "300"] && model.strip?.exists == true && model.displays.first?.wallpaper == nil)
    }

    @Test func anEntryPlaysWithItsOwnPreset() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        _ = try fixture.world.service.savePreset(key: "100", name: "Тихий", properties: [:], options: OptionValues(volume: 0.2, rate: 0.5))
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        #expect(model.strip?.presets == ["100": ["Тихий"]])
        let first = try #require(model.strip?.entries.first?.entryID)
        await model.perform(.stripEntryPreset(first, name: "Тихий")).value
        let items = fixture.agent.playlistObject?["items"] as? [[String: Any]] ?? []
        let options = items.first?["options"] as? [String: Any]
        #expect(options?["volume"] as? Double == 0.2 && options?["rate"] as? Double == 0.5 && items.last?["options"] == nil)
        #expect(model.stripView(selection: []).thumbs.first?.presetName == "Тихий")
        await model.perform(.stripEntryPreset(first, name: nil)).value
        #expect((fixture.agent.playlistObject?["items"] as? [[String: Any]])?.first?["options"] == nil)
    }

    @Test func aPlaylistChangedWhileNoWallpapersRunBeginsWhenTheyDo() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.running = false
        await model.refresh(includeJob: false)
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        #expect(model.strip?.entries.count == 2 && model.message?.text.hasSuffix(Text.stripSentLater) == true)
        #expect(requests(fixture, named: "set-playlist").isEmpty || fixture.agent.playlistObject == nil)
        fixture.agent.running = true
        await model.poll(includeJob: false)
        #expect(fixture.agent.playlistObject != nil && model.displays.first?.playsStrip == true)
    }
}

@Suite @MainActor struct SettingsWindowTests {
    @Test func aControlExistsOnlyWhenTheAgentListsItsCapability() async throws {
        let old = try await started(["video", "mute", "options", "playlist", "rules", "error-codes"])
        defer { old.sandbox.remove() }
        let before = old.model.settingsWindowView
        #expect(before.performance.first?.rows.map(\.id) == ["onBattery", "lowPowerMode"])
        #expect(before.section("quality")?.rows.map(\.id) == ["fps", "sceneScale"] && before.section("quality")?.offersPresets == false)
        #expect(before.row("safeMode") == nil && before.row("audioOutput") == nil && before.row(SettingsWindowView.loginItemID) != nil)
        // Without `playback-rules` the battery has no «Остановить».
        if case .choice(let choices)? = before.row("onBattery")?.control { #expect(choices.map(\.value) == ["keep", "pause"]) } else { Issue.record("no list") }

        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let view = fixture.model.settingsWindowView
        // «Воспроизведение» in Wallpaper Engine's order; no «…проигрывает аудио» without `other-audio`.
        #expect(view.performance.map(\.title) == ["Воспроизведение", "Качество"])
        #expect(view.section("playback")?.rows.map(\.id) == ["whenFocused", "whenCovered", "whenFullscreen", "whenDisplayAsleep", "onBattery", "lowPowerMode"])
        #expect(view.section("quality")?.rows.map(\.id) == ["fps", "msaa", "postprocessing", "textureResolution", "shadows", "volumetrics", "reflection", "sceneScale"])
        #expect(view.section("quality")?.offersPresets == true)
        // Round 3 added «Обновления Мастерской» and «Ещё»; 1.1.0 «Внешний вид» in front; 1.1.1 the
        // keeper's «Кнопка «ЗАПУСТИТЬ» в Steam» after «Steam».
        #expect(view.general.map(\.id) == ["appearance", "startup", "sound", "screensaver", "steam", "steamRow", "updates", "more"])
        #expect(view.section("startup")?.rows.map(\.label) == ["Запускать при входе в систему", "Защита от сбоев:"])
        #expect(view.section("sound")?.rows.map(\.id) == ["audioOutput", "audioRule", "audioGain", "audioThreshold"])
        if case .choice(let choices)? = view.row("whenCovered")?.control {
            #expect(choices.map(\.title) == ["Продолжать работу", "Заглушить", "Пауза", "Остановить (освободить память)"])
        } else { Issue.record("no list") }
        #expect(view.row("whenCovered")?.value == .string("pause") && view.row("audioGain")?.value == .number(50) && view.row("fps")?.value == .number(30))
    }

    @Test func aChangeGoesAtOnceAndCancelPutsBackWhatTheWindowOpenedWith() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.settingsOpened).value
        #expect(model.settingsBaseline != nil && !model.settingsWindowView.hasChanges)
        await model.perform(.setEngineSetting(.whenFullscreen, value: .string("stop"))).value
        #expect(requests(fixture, named: "set-rules").last?["rules"] as? [String: String] == ["whenFullscreen": "stop"])
        #expect(model.snapshot?.rules?.value(of: .whenFullscreen) == .string("stop") && model.message?.text == "«Другое приложение в полный экран»: Остановить (освободить память).")
        await model.perform(.setEngineSetting(.audioGain, value: .number(120))).value
        await model.perform(.setEngineSetting(.fps, value: .number(45))).value
        #expect(model.snapshot?.rules?.fps == 45 && model.settingsWindowView.row("fps")?.noteIsWarning == true)
        await model.perform(.setLoginItem(true)).value
        await model.perform(.setOpenSteamPageOnSubscribe(false)).value
        #expect(model.settingsWindowView.hasChanges)
        // A value the rule does not take is not sent.
        let sent = requests(fixture, named: "set-rules").count
        await model.perform(.setEngineSetting(.whenFocused, value: .string("stop"))).value
        #expect(requests(fixture, named: "set-rules").count == sent && model.message?.isError == true)
        // «Низкое»: the seven of the quality in one request.
        await model.perform(.applyQualityPreset(.low)).value
        let preset = requests(fixture, named: "set-rules").last?["rules"] as? [String: Any]
        #expect(preset?.count == 7 && preset?["fps"] as? Int == 10 && preset?["msaa"] as? String == "none" && preset?["reflection"] as? Bool == false)
        // «Отмена»: everything back in one request, and the two switches.
        await model.perform(.settingsCancelled).value
        let rules = try #require(model.snapshot?.rules)
        #expect(rules.value(of: .whenFullscreen) == .string("pause") && rules.value(of: .audioGain) == .number(50) && rules.fps == 30)
        #expect(rules.value(of: .shadows) == .string("medium") && rules.value(of: .reflection) == .bool(true))
        #expect(!model.loginItemEnabled && model.windowState.openSteamPageOnSubscribe && model.settingsBaseline == nil)
        #expect(model.message?.text.hasPrefix("Настройки возвращены") == true)
        // «ОК» keeps what was changed.
        await model.perform(.settingsOpened).value
        await model.perform(.setEngineSetting(.safeMode, value: .bool(false))).value
        await model.perform(.settingsAccepted).value
        #expect(model.snapshot?.rules?.value(of: .safeMode) == .bool(false) && model.settingsBaseline == nil)
    }

    @Test func aSettingOfACapabilityTheAgentLacksIsNeverSent() async throws {
        let fixture = try await started(["video", "mute", "options", "rules"])
        defer { fixture.sandbox.remove() }
        await fixture.model.perform(.setEngineSetting(.msaa, value: .string("x4"))).value
        #expect(requests(fixture, named: "set-rules").isEmpty && fixture.model.message?.isError == true)
        await fixture.model.perform(.applyQualityPreset(.high)).value
        // Only the frame rate is a rule of this agent.
        #expect(requests(fixture, named: "set-rules").last?["rules"] as? [String: Int] == ["fps": 25])
    }
}

@Suite @MainActor struct RoundTwoFlowTests {
    @Test func safeStartAsksOnceAndOKRestores() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = roundTwo
        fixture.agent.restoreSkipped = "two abnormal ends in a row"
        fixture.agent.restorable = fixture.folder("100")
        let model = fixture.model
        await model.start(startAgent: false)
        let question = try #require(model.safeStart)
        #expect(question.reason == "two abnormal ends in a row" && question.protect && question.offersProtection)
        await model.perform(.safeStartAnswer(restore: true, protect: false)).value
        #expect(fixture.agent.restores == 1 && model.safeStart == nil && model.displays.first?.wallpaper?.source == fixture.folder("100"))
        #expect(model.snapshot?.rules?.value(of: .safeMode) == .bool(false))
        #expect(model.message?.text == "Последние обои возвращены. Защита от сбоев выключена: после сбоя обои будут показаны сразу.")
        // «Отмена» stays without wallpapers and is not asked again for this start.
        let declined = try ModelFixture()
        defer { declined.sandbox.remove() }
        declined.agent.capabilities = roundTwo
        declined.agent.restoreSkipped = "again"
        await declined.model.start(startAgent: false)
        await declined.model.perform(.safeStartAnswer(restore: false, protect: true)).value
        #expect(declined.agent.restores == 0 && declined.model.safeStart == nil && requests(declined, named: "set-rules").isEmpty)
        // An agent that has no `restore` is not asked about at all.
        let old = try ModelFixture()
        defer { old.sandbox.remove() }
        old.agent.capabilities = ["video", "mute"]
        old.agent.restoreSkipped = "old"
        await old.model.start(startAgent: false)
        #expect(old.model.safeStart == nil)
    }

    @Test func stopAndPlayKeepTheWallpaperChosen() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.apply(itemID: "100", display: nil)).value
        await model.perform(.stopPlayback(display: 1)).value
        #expect(model.displays.first?.isStopped == true && model.displays.first?.wallpaper?.source == fixture.folder("100") && model.offersStopPlay)
        await model.perform(.play(display: 1)).value
        #expect(model.displays.first?.isStopped == false && model.displays.first?.playing == true)
        let old = try await started(["video", "mute"])
        defer { old.sandbox.remove() }
        await old.model.perform(.stopPlayback(display: 1)).value
        #expect(!old.model.offersStopPlay && old.model.message?.text == Text.stopPlayNotInAgent && requests(old, named: "stop-playback").isEmpty)
    }

    @Test func openOfflineImportsAndShowsTheFirst() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let own = try fixture.world.personalItem("mine/clip", title: "Свой клип")
        await model.perform(.openOffline([own.path])).value
        let entry = try #require(model.items.first { $0.title == "Свой клип" })
        #expect(entry.origin == .local && model.displays.first?.wallpaper?.source == entry.folderPath)
        #expect(model.message?.isError == false && model.message?.text.contains("Свой клип") == true)
    }

    @Test func applyToAllCopiesTheTickedOptionsAndMakesThemTheDefaults() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.apply(itemID: "300", display: nil)).value
        await model.perform(.showSettings(itemID: "100")).value
        await model.perform(.setOption(itemID: "100", name: .flip, value: .bool(true))).value
        await model.perform(.setOption(itemID: "100", name: .rate, value: .number(0.5))).value
        await model.perform(.setOption(itemID: "100", name: .volume, value: .number(0.3))).value
        let view = try #require(model.applyToAllView(itemID: "100", selection: ["300"]))
        #expect(view.title == "Океан" && view.selection == ["300", "100"])
        // A box per shared option this wallpaper has a control for; the rate is not ticked.
        #expect(view.rows.first { $0.id == "rate" }?.checked == false && view.rows.first { $0.id == "flip" }?.checked == true)
        #expect(view.rows.first { $0.id == "volume" }?.value == "30 %" && !view.rows.contains { $0.id == "parallax" })
        await model.perform(.applySharedToAll(itemID: "100", options: ["flip", "volume"], selection: nil)).value
        let service = fixture.world.service
        #expect(try service.savedSettings(key: "300").options.flip == true && service.savedSettings(key: "300").options.volume == 0.3)
        #expect(try service.savedSettings(key: "300").options.rate == nil && service.savedSettings(key: "200").options.flip == true)
        #expect(try service.defaultOptionValues().flip == true && service.defaultOptionValues().volume == 0.3 && service.defaultOptionValues().rate == nil)
        // The display that shows «Stock» on its own took the two values at once.
        #expect(model.displays.first?.wallpaper?.options?.flip == true && model.displays.first?.wallpaper?.options?.volume == 0.3)
        #expect(model.message?.text.hasPrefix("Настроек скопировано: 2. Изменено обоев: 2 из 3. Они же стали значениями по умолчанию") == true)
        // Only the chosen wallpapers: the defaults stay.
        await model.perform(.setOption(itemID: "100", name: .rate, value: .number(1.5))).value
        await model.perform(.applySharedToAll(itemID: "100", options: ["rate"], selection: ["200", "100"])).value
        #expect(try service.savedSettings(key: "200").options.rate == 1.5 && service.savedSettings(key: "300").options.rate == nil)
        #expect(try service.defaultOptionValues().rate == nil)
        // A wallpaper that comes later plays with the defaults.
        let later = try fixture.world.personalItem("mine/later", title: "Позже")
        await model.perform(.addPaths([later.path])).value
        let added = try #require(model.items.first { $0.title == "Позже" })
        await model.perform(.apply(itemID: added.id, display: nil)).value
        #expect((requests(fixture, named: "set").last?["options"] as? [String: Any])?["flip"] as? Bool == true)
        await model.perform(.applySharedToAll(itemID: "100", options: [], selection: nil)).value
        #expect(model.message?.text == Text.applyToAllNothingTicked)
    }

    @Test func presetsAreSharedInWallpaperEnginesJSONAndReadBack() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.setOption(itemID: "100", name: .volume, value: .number(0.7))).value
        await model.perform(.setOption(itemID: "100", name: .flip, value: .bool(true))).value
        await model.perform(.sharePreset(itemID: "100")).value
        let shared = try #require(model.sharedPreset)
        let object = try #require((try JSONSerialization.jsonObject(with: Data(shared.json.utf8))) as? [String: Any])
        // The flat object with Wallpaper Engine's key names: whole percent, its own flip key.
        #expect(object["volume"] as? Int == 70 && object["alignmentfliph"] as? Bool == true && shared.itemID == "100" && shared.title == "Океан")
        // «Копировать» puts Base64 of the text on the clipboard.
        await model.perform(.copySharedPreset(itemID: "100")).value
        let copied = try #require(fixture.recorder.copied.last)
        #expect(Data(base64Encoded: copied).map { String(decoding: $0, as: UTF8.self) } == shared.json)
        // Pasted into another wallpaper (as Base64, and as plain JSON with another value).
        await model.perform(.applySharedPreset(itemID: "300", text: copied)).value
        #expect(try fixture.world.service.savedSettings(key: "300").options.volume == 0.7 && fixture.world.service.savedSettings(key: "300").options.flip == true)
        #expect(model.message?.text.contains("Пресет из Base64") == true)
        await model.perform(.applySharedPreset(itemID: "300", text: #"{"volume": 15, "rate": 150}"#)).value
        let saved = try fixture.world.service.savedSettings(key: "300").options
        #expect(saved.volume == 0.15 && saved.rate == 1.5 && saved.flip == true)
        // A text that is neither is refused and changes nothing.
        await model.perform(.applySharedPreset(itemID: "300", text: "not a preset")).value
        #expect(model.message?.isError == true && model.message?.text.hasPrefix("Текст пресета не прочитан") == true)
        #expect(try fixture.world.service.savedSettings(key: "300").options.volume == 0.15)
        // The menu «Загрузить → Из буфера обмена» reads Wallpaper Engine's text too.
        await model.perform(.loadPresetText(itemID: "200", text: copied, source: .clipboard)).value
        #expect(try fixture.world.service.savedSettings(key: "200").options.volume == 0.7)
        model.closeSharedPreset()
        #expect(model.sharedPreset == nil)
    }

    @Test func theAgentsMenuIsToldAboutSavedPlaylistsAndTheWallpapersShownLast() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.apply(itemID: "100", display: nil)).value
        await model.perform(.apply(itemID: "300", display: nil)).value
        await model.perform(.stripToggle(keys: ["100", "300"])).value
        await model.perform(.stripSave("Утро")).value
        await model.waitUntilIdle()
        await model.writeCatalogue()
        let url = fixture.sandbox.paths.agentCatalogue
        #expect(url.lastPathComponent == "agent-catalog.json")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let object = try #require((try JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any])
        let playlists = try #require(object["playlists"] as? [[String: Any]])
        #expect(playlists.count == 1 && playlists[0]["name"] as? String == "Утро")
        let playlist = try #require(playlists[0]["playlist"] as? [String: Any])
        #expect((playlist["items"] as? [[String: Any]])?.compactMap { $0["path"] as? String } == [fixture.folder("100"), fixture.folder("300")])
        #expect(playlist["mode"] as? String == "timer" && playlist["interval"] as? Int == 3600)
        let recent = try #require(object["recent"] as? [[String: Any]])
        #expect(recent.map { $0["title"] as? String } == ["Stock", "Океан"] && recent.allSatisfy { $0["kind"] as? String == "wallpaper" })
        #expect((recent[0]["payload"] as? [String: Any])?["path"] as? String == fixture.folder("300") && (recent[0]["payload"] as? [String: Any])?["request"] == nil)
        // No temporary file is left next to it.
        let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(!names.contains { $0.hasSuffix(".tmp") })
        // An agent without the capability reads no such file, and none is written for it.
        let old = try await started(["video", "mute", "playlist"])
        defer { old.sandbox.remove() }
        await old.model.perform(.apply(itemID: "100", display: nil)).value
        await old.model.writeCatalogue()
        #expect(!FileManager.default.fileExists(atPath: old.sandbox.paths.agentCatalogue.path))
    }

    @Test func theCatalogueFileStaysBelowWhatTheAgentReads() {
        let item: [String: Any] = ["key": "k", "path": String(repeating: "p", count: 4000), "muted": true]
        let playlist: [String: Any] = ["name": "x", "items": Array(repeating: item, count: 400), "mode": "manual"]
        let data = CatalogueFile.encode(playlists: (0..<5).map { ("Список \($0)", playlist) }, recent: [("Обои", ["path": "/a", "muted": false])])
        #expect(data.count <= CatalogueFile.maximumBytes)
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        #expect((object?["playlists"] as? [Any])?.count == 1 && (object?["recent"] as? [Any])?.count == 1)
    }
}

@Suite @MainActor struct RoundTwoPanelTests {
    @Test func theRowsOfTheAlignmentFollowWhatIsChosen() async throws {
        let fixture = try await started()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.perform(.apply(itemID: "100", display: nil)).value
        await model.perform(.showSettings(itemID: "100")).value
        var playback = try #require(model.settingsView).playback
        // «Заполнить»: «Позиция» is there, the three of «Свободный» are not; a video takes no «Запись звука».
        #expect(playback.row(.position)?.present == true && playback.row(.panX)?.present == false && playback.row(.zoom)?.present == false)
        #expect(playback.row(.audio)?.present == false && playback.row(.volume)?.present == true)
        await model.perform(.setOption(itemID: "100", name: .scaling, value: .string("free"))).value
        await model.perform(.setOption(itemID: "100", name: .zoom, value: .number(250))).value
        await model.perform(.setOption(itemID: "100", name: .panX, value: .number(10))).value
        playback = try #require(model.settingsView).playback
        #expect(playback.row(.position)?.present == false && playback.row(.panX)?.value == .number(10) && playback.row(.zoom)?.value == .number(250))
        #expect(playback.row(.panY)?.present == true)
        let saved = try fixture.world.service.savedSettings(key: "100").options
        #expect(saved.scaling == "free" && saved.zoom == 250 && saved.panX == 10)
        #expect((requests(fixture, named: "set-options").last?["options"] as? [String: Any])?["panX"] as? Int == 10)
        // The order of «Свойства» is the Windows version's, with «Громкость» first.
        #expect(OptionName.propertySection.prefix(5) == [.volume, .rate, .parallax, .audio, .scaling] && OptionName.playbackSection == [.fps])
        // «Вывод звука» off: the slider gives way to Wallpaper Engine's sentence.
        await model.perform(.setEngineSetting(.audioOutput, value: .bool(false))).value
        let volume = try #require(model.settingsView?.playback.row(.volume))
        #expect(!volume.enabled && volume.reason == "Звук отключен в общих настройках")
    }

    @Test func anAgentOfBeforeHasNoFreeAlignmentAndNoNewRows() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["video", "mute", "options", "audio"]
        fixture.agent.refused = [:]
        fixture.agent.increment6Options = true
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.apply(itemID: "100", display: nil)).value
        await fixture.model.perform(.showSettings(itemID: "100")).value
        let playback = try #require(fixture.model.settingsView).playback
        #expect(playback.row(.scaling)?.choices?.map(\.value) == [.string("fill"), .string("fit"), .string("center"), .string("stretch")])
        #expect(OptionName.roundTwo.allSatisfy { playback.row($0)?.present == false })
        // None of the five is sent to it.
        try fixture.world.service.changeSettings(key: "300") { $0.options.zoom = 200; $0.options.scaling = "free"; $0.options.audio = false }
        await fixture.model.perform(.apply(itemID: "300", display: nil)).value
        #expect(requests(fixture, named: "set").last?["options"] == nil)
    }

    @Test func recordingIsOfferedForAWallpaperThatDeclaresIt() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        let project = #"{"type":"web","file":"index.html","title":"Спектр","general":{"supportsaudioprocessing":true,"properties":{"bars":{"order":1,"text":"Bars","type":"slider","min":1,"max":64,"value":32}}}}"#
        let web = try fixture.world.webItem("sources/400", project: project)
        _ = fixture.world.service.importPaths([web.path])
        fixture.agent.capabilities = roundTwo
        fixture.agent.refused = [:]
        fixture.agent.increment6Options = true
        fixture.agent.roundTwoOptions = true
        fixture.agent.kinds = ["400": "web"]
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.showSettings(itemID: "400")).value
        let subject = try #require(fixture.model.settingsSubject)
        #expect(subject.declaresAudio)
        let row = try #require(fixture.model.settingsView?.playback.row(.audio))
        #expect(row.present && row.value == .bool(true))
        await fixture.model.perform(.setOption(itemID: "400", name: .audio, value: .bool(false))).value
        #expect(try fixture.world.service.savedSettings(key: "400").options.audio == false)
    }
}

extension AppModel {
    /// «Все обои»: a test written before playlists were places (1.1.1 touch-up) sees every
    /// wallpaper in the grid, also one that is in a playlist.
    func showEverything() async {
        var everything = filter
        everything.place = .all
        setFilter(everything)
        await waitUntilIdle()
    }
}
