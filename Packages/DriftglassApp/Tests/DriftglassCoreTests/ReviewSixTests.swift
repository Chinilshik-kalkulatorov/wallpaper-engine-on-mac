import DriftglassCore
import Foundation
import LibraryKit
import Testing

// The review of increment 6, the window side: one regression test per finding that a unit test
// can reach. The fake agent is the one of `AppModelTests.swift`.

@Suite @MainActor struct ReviewSixOptionTests {
    /// Finding 1: an agent that lists `audio` but refuses the eight names (the first stage of the
    /// increment 6 agent was one) gets the wallpaper once more without them, and a rate below
    /// 25 % never reaches an agent that refuses it.
    @Test func anAgentThatRefusesTheNewNamesStillShowsTheWallpaper() async throws {
        let fixture = try await sixFixture(capabilities: incrementSix + ["playlist"], increment6Options: false)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        try fixture.world.service.changeSettings(key: "100") { $0.options = OptionValues(rate: 0.1, color: true, brightness: 70) }
        // Nothing shows: the window cannot tell, and `audio` makes it send the eight.
        #expect(model.snapshot?.knows(.color) == true)
        await model.execute(.apply(itemID: "100", display: nil))
        let sets = fixture.agent.lines(named: "set")
        #expect(sets.count == 2, "\(sets)")
        let first = try sentObject(sets.first)["options"] as? [String: Any] ?? [:]
        let second = try sentObject(sets.last)["options"] as? [String: Any] ?? [:]
        #expect(first["color"] as? Bool == true && first["rate"] as? Double == 0.1)
        #expect(second.keys.sorted() == ["rate"] && second["rate"] as? Double == 0.25, "\(second)")
        #expect(model.displays.first?.wallpaper?.source?.hasSuffix("100") == true)
        #expect(model.message?.text.contains(Text.engineOptionsNotInAgent) == true && model.message?.isError == true, "\(model.message?.text ?? "")")
        // Now it shows, and its report has none of the eight: they are not sent again, and the
        // rate slider stops at 25 %.
        #expect(model.snapshot?.knows(.color) == false && model.snapshot?.rateRange == OptionValues.legacyRateRange)
        await model.execute(.showSettings(itemID: "100"))
        #expect(model.settingsView?.playback.row(.rate)?.range?.lowerBound == 0.25)
        let before = fixture.agent.lines(named: "set-options").count
        await model.execute(.setOption(itemID: "100", name: .rate, value: .number(0.1)))
        #expect(fixture.agent.lines(named: "set-options").count == before && model.message?.text == Text.rateOutsideAgent(OptionValues.legacyRateRange))
        // A playlist that holds such a wallpaper is handed over too.
        await model.execute(.stop(display: nil))
        await model.execute(.createPlaylist("Вечер", adding: ["100"]))
        await model.execute(.assignPlaylist("Вечер", display: 1))
        let playlists = fixture.agent.lines(named: "set-playlist")
        #expect(playlists.count >= 1 && model.message?.isError == false, "\(model.message?.text ?? "")")
        let items = ((try sentObject(playlists.last)["playlist"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
        #expect((items.first?["options"] as? [String: Any])?["color"] == nil)
    }

    /// Finding 1, the other half: an agent of before increment 6 (0.5.0) never gets a rate below 25 %.
    @Test func anAgentOfBeforeGetsNoRateBelowAQuarter() async throws {
        let fixture = try await sixFixture(capabilities: incrementFour, increment6Options: false)
        defer { fixture.sandbox.remove() }
        try fixture.world.service.changeSettings(key: "100") { $0.options = OptionValues(rate: 0.1) }
        await fixture.model.execute(.apply(itemID: "100", display: nil))
        let set = try sentObject(fixture.agent.lines(named: "set").last)
        #expect(set["options"] as? [String: Double] == ["rate": 0.25] && fixture.agent.lines(named: "set").count == 1)
        #expect(fixture.model.message?.isError == false, "\(fixture.model.message?.text ?? "")")
        // The agent of increment 6 gets 10 %.
        let six = try await sixFixture()
        defer { six.sandbox.remove() }
        try six.world.service.changeSettings(key: "100") { $0.options = OptionValues(rate: 0.1) }
        await six.model.execute(.apply(itemID: "100", display: nil))
        #expect(try sentObject(six.agent.lines(named: "set").last)["options"] as? [String: Double] == ["rate": 0.1])
    }
}

@Suite @MainActor struct ReviewSixResetTests {
    /// Finding 2: each «Сбросить» puts back what stands under its heading.
    @Test func eachResetTakesBackTheOptionsOfItsOwnSection() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.clarified = true
        await model.execute(.apply(itemID: "100", display: nil))
        let changes: [(OptionName, DriftglassCore.PropertyValue)] = [(.volume, .number(0.4)), (.fps, .number(24)), (.scaling, .string("fit")), (.flip, .bool(true)),
                                                      (.color, .bool(true)), (.brightness, .number(70))]
        for (name, value) in changes {
            await model.execute(.setOption(itemID: "100", name: name, value: value))
        }
        await model.execute(.showSettings(itemID: "100"))
        var playback = try #require(model.settingsView?.playback)
        #expect(playback.canReset && playback.canResetPropertyOptions)
        // «Свойства»: scaling, flip, colour and (round 2 of increment 11: «Громкость» stands inside
        // «Свойства») the loudness back; the frame-rate limit stays.
        await model.execute(.resetProperties(itemID: "100", options: OptionName.propertySection))
        #expect(try fixture.world.service.savedSettings(key: "100").options == OptionValues(fps: 24))
        #expect(fixture.agent.optionsInForce.scaling == "fill" && fixture.agent.optionsInForce.flip == false && fixture.agent.optionsInForce.brightness == 50)
        #expect(fixture.agent.optionsInForce.volume == 1 && fixture.agent.optionsInForce.fps == 24)
        #expect(model.message?.text == Text.propertiesAndOptionsReset(displays: 0, live: 1), "\(model.message?.text ?? "")")
        let nulls = try sentObject(fixture.agent.lines(named: "set-options").last)["options"] as? [String: Any] ?? [:]
        // The names this agent knows: the five of round 2 are not among them.
        #expect(Set(nulls.keys) == Set(OptionName.propertySection.filter { !OptionName.roundTwo.contains($0) }.map(\.rawValue)) && nulls.values.allSatisfy { $0 is NSNull })
        playback = try #require(model.settingsView?.playback)
        #expect(playback.canReset && !playback.canResetPropertyOptions)
        // The closed group of our own rows: the frame-rate limit alone.
        await model.execute(.resetOptions(itemID: "100", names: OptionName.playbackSection))
        #expect(try fixture.world.service.savedSettings(key: "100").options.isEmpty)
        #expect(fixture.agent.optionsInForce.volume == 1 && model.message?.text == Text.playbackOptionsReset(displays: 0, live: 1))
        playback = try #require(model.settingsView?.playback)
        #expect(!playback.canReset && !playback.canResetPropertyOptions)
    }

    /// Finding 2 with properties: the «Свойства» reset sets the page again without its values and
    /// without the options of that heading.
    @Test func thePropertiesResetAlsoTakesBackTheOptionsShownWithThem() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let page = try fixture.world.webItem("sources/400")
        _ = fixture.world.service.importPaths([page.path])
        await model.execute(.reloadLibraryQuietly)
        await model.execute(.apply(itemID: "400", display: nil))
        await model.execute(.setProperty(itemID: "400", name: "speed", value: .number(7)))
        await model.execute(.setOption(itemID: "400", name: .flip, value: .bool(true)))
        await model.execute(.setOption(itemID: "400", name: .volume, value: .number(0.3)))
        await model.execute(.resetProperties(itemID: "400", options: OptionName.propertySection))
        let saved = try fixture.world.service.savedSettings(key: "400")
        // Round 2: the loudness is one of «Свойства» and goes back with them.
        #expect(saved.properties.isEmpty && saved.options == OptionValues())
        let set = try sentObject(fixture.agent.lines(named: "set").last)
        #expect((set["options"] as? [String: Any] ?? [:]).isEmpty && (set["properties"] as? [String: Any] ?? [:]).isEmpty)
        #expect(model.message?.text == Text.propertiesAndOptionsReset(displays: 1))
        // Without names it is the reset of before: the options stay.
        await model.execute(.setProperty(itemID: "400", name: "speed", value: .number(5)))
        await model.execute(.setOption(itemID: "400", name: .flip, value: .bool(true)))
        await model.execute(.resetProperties(itemID: "400"))
        #expect(try fixture.world.service.savedSettings(key: "400").options.flip == true && model.message?.text == Text.propertiesReset(displays: 1))
    }

    /// Finding 3: «Сбросить» of «Ваши пресеты» has a question that names what will be lost.
    @Test func resettingEverythingIsAskedFirstWithWhatIsLost() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        try fixture.world.service.changeSettings(key: "100") {
            $0.options = OptionValues(rate: 0.5, color: true)
            $0.properties = ["speed": .number(3), "trails": .bool(false)]
        }
        await model.execute(.showSettings(itemID: "100"))
        let question = try #require(model.resetAllQuestion(itemID: "100"))
        #expect(question.title == Text.resetAllQuestion(title: "Океан"))
        #expect(question.text.contains("свойств (2)") && question.text.contains("Скорость воспроизведения") && question.text.contains("Показать настройки цвета")
            && question.text.contains("Отменить это нельзя"), "\(question.text)")
        #expect(model.resetAllQuestion(itemID: "300") == nil, "only for the wallpaper the panel shows")
        // Asking changed nothing.
        #expect(try fixture.world.service.savedSettings(key: "100").properties.count == 2)
    }
}

@Suite @MainActor struct ReviewSixPresetTests {
    /// Finding 8: a preset for a wallpaper whose project.json cannot be read loads no property
    /// value it cannot check, and says so; its options are loaded.
    @Test func aPresetForAnUnreadableWallpaperLoadsNoUncheckedProperty() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let page = try fixture.world.webItem("sources/400")
        _ = fixture.world.service.importPaths([page.path])
        await model.execute(.reloadLibraryQuietly)
        let folder = try #require(model.items.first { $0.id == "400" }?.folderPath)
        try Data("{ not json".utf8).write(to: URL(fileURLWithPath: folder).appendingPathComponent("project.json"))
        await model.execute(.showSettings(itemID: "400"))
        let text = #"{"format":"driftglass-preset","version":1,"properties":{"speed":4,"anything":"x"},"options":{"color":true}}"#
        await model.execute(.loadPresetText(itemID: "400", text: text, source: .clipboard))
        let saved = try fixture.world.service.savedSettings(key: "400")
        #expect(saved.properties.isEmpty && saved.options.color == true)
        #expect(model.message?.isError == true && model.message?.text.contains(Text.presetPropertiesUnchecked(["anything", "speed"])) == true,
                "\(model.message?.text ?? "")")
    }

    /// Finding 8, while it shows: what the agent lists for it decides.
    @Test func whileItShowsTheAgentsListDecides() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let page = try fixture.world.webItem("sources/400")
        _ = fixture.world.service.importPaths([page.path])
        await model.execute(.reloadLibraryQuietly)
        fixture.agent.declared["400"] = [PropertyDescription(name: "speed", type: "slider", label: "Speed", settable: true, value: .number(1), min: 0, max: 10)]
        await model.execute(.apply(itemID: "400", display: nil))
        let folder = try #require(model.items.first { $0.id == "400" }?.folderPath)
        try Data("{ not json".utf8).write(to: URL(fileURLWithPath: folder).appendingPathComponent("project.json"))
        let text = #"{"format":"driftglass-preset","version":1,"properties":{"speed":"4","anything":"x"}}"#
        await model.execute(.loadPresetText(itemID: "400", text: text, source: .clipboard))
        #expect(try fixture.world.service.savedSettings(key: "400").properties == ["speed": .number(4)])
        #expect(model.message?.text.contains(Text.presetValuesNotDeclared(["anything"])) == true, "\(model.message?.text ?? "")")
    }

    /// Finding 9: a display whose agent refused the live change is named.
    @Test func applyingToAllNamesTheDisplaysThatRefused() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.execute(.apply(itemID: "300", display: nil))
        try fixture.world.service.changeSettings(key: "100") { $0.options = OptionValues(rate: 0.5, flip: true) }
        fixture.agent.refusedOptions = ["rate"]
        await model.execute(.showSettings(itemID: "100"))
        await model.execute(.applyOptionsToAll(itemID: "100"))
        let text = model.message?.text ?? ""
        #expect(model.message?.isError == true && text.hasPrefix("Параметры записаны всем обоям библиотеки") && text.contains("На ходу не применено (дисплеев: 1)")
            && text.contains("does not take that value"), "\(text)")
        // Saved all the same.
        #expect(try fixture.world.service.savedSettings(key: "300").options.rate == 0.5)
    }

    /// Finding 6: a clipboard text over the limit reads as too large, also when the cut falls
    /// inside a character of several bytes.
    @Test func aLongClipboardTextIsTooLargeNotNotJSON() throws {
        func error(_ text: String) -> PresetDocument.ReadError? {
            do {
                _ = try PresetDocument.read(PresetDocument.bounded(text))
                return nil
            } catch {
                return error
            }
        }
        let cyrillic = String(repeating: "я", count: PresetDocument.maximumBytes)  // two bytes each: 512 KiB
        let cut = PresetDocument.bounded(cyrillic)
        #expect(!cut.isEmpty && cut.utf8.count > PresetDocument.maximumBytes && cut.utf8.count <= PresetDocument.maximumBytes + 4)
        if case .tooLarge? = error(cyrillic) {} else { Issue.record("a long Cyrillic text: \(String(describing: error(cyrillic)))") }
        // Odd offsets: one ASCII byte first, so that the cut falls in the middle of a letter.
        let shifted = "a" + cyrillic
        if case .tooLarge? = error(shifted) {} else { Issue.record("shifted: \(String(describing: error(shifted)))") }
        let emoji = String(repeating: "🙂", count: PresetDocument.maximumBytes / 3)
        if case .tooLarge? = error(emoji) {} else { Issue.record("emoji: \(String(describing: error(emoji)))") }
        // Up to the limit nothing is cut.
        let fits = String(repeating: "я", count: PresetDocument.maximumBytes / 2)
        #expect(PresetDocument.bounded(fits) == fits && PresetDocument.bounded("") == "")
        let exactlyOver = String(repeating: "a", count: PresetDocument.maximumBytes + 1)
        #expect(PresetDocument.bounded(exactlyOver) == exactlyOver)
    }
}

@Suite @MainActor struct ReviewSixSoundTests {
    /// Finding 7: «Запросить разрешение» is not offered while a request is out, nor when the
    /// permission is denied.
    @Test func thePermissionButtonWaitsForItsReply() async throws {
        let fixture = try await sixFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.audio = AudioStatus(rule: "on", permission: "not-determined", source: "system", demand: [1])
        fixture.agent.permissionAnswer = "granted"
        await model.refresh(includeJob: false)
        #expect(model.audioView.canAskPermission && !model.audioView.asking)
        var seen: [(asking: Bool, canAsk: Bool)] = []
        model.onChange = { seen.append((model.audioView.asking, model.audioView.canAskPermission)) }
        await model.execute(.requestAudioPermission)
        #expect(seen.contains { $0.asking && !$0.canAsk }, "the button is off while the request is out")
        #expect(!model.askingAudioPermission && !model.audioView.asking)
        #expect(fixture.agent.lines(named: "audio-permission").count == 1)
        fixture.agent.audio = AudioStatus(rule: "on", permission: "denied", source: "system", demand: [1])
        await model.refresh(includeJob: false)
        #expect(!model.audioView.canAskPermission && model.audioView.permissionDenied)
    }

    @Test func theNewRefusalOfTheAgentHasWords() {
        #expect(Text.agentCodeMeaning("audio-unavailable")?.contains("системному звуку") == true)
    }
}

@Suite struct AudioHelperCheckTests {
    nonisolated(unsafe) static let goodInfo: [String: Any] = [
        "CFBundleIdentifier": "local.driftglass.audio", "CFBundleExecutable": "driftglass-audio", "CFBundleName": "Wallpaper Engine",
        "CFBundleDisplayName": "Driftglass Audio", "LSUIElement": true, "NSAudioCaptureUsageDescription": "Wallpaper Engine слушает звук, чтобы обои реагировали на музыку.",
    ]
    static let leaf = "60115a65aabbccddeeff00112233445566778899"
    static func signature(_ requirement: String, entitlements: [String] = ["com.apple.security.device.audio-input"], runtime: Bool = true) -> AudioHelperCheck.Signature {
        AudioHelperCheck.Signature(identifier: "local.driftglass.audio", entitlements: entitlements, hardenedRuntime: runtime,
                                   designatedRequirement: requirement, valid: true)
    }

    /// Finding 5: what the bundle's self-test checks about the helper.
    @Test func aRightHelperPassesAndEachFaultIsNamed() {
        let named = "identifier \"local.driftglass.audio\" and certificate leaf = H\"\(Self.leaf.uppercased())\""
        let app = AudioHelperCheck.Signature(identifier: "local.driftglass.app", entitlements: [], hardenedRuntime: true,
                                             designatedRequirement: "identifier \"local.driftglass.app\" and certificate leaf = H\"\(Self.leaf)\"", valid: true)
        #expect(AudioHelperCheck.problems(info: Self.goodInfo, helper: Self.signature(named), app: app, certificate: Self.leaf).isEmpty)
        // Ad hoc, no identity named: fine.
        let adhoc = Self.signature("cdhash H\"0123\"")
        let adhocApp = AudioHelperCheck.Signature(identifier: "x", entitlements: [], hardenedRuntime: true, designatedRequirement: "cdhash H\"4567\"", valid: true)
        #expect(AudioHelperCheck.problems(info: Self.goodInfo, helper: adhoc, app: adhocApp, certificate: nil).isEmpty)
        // With the identity, ad hoc is a fault for both.
        #expect(AudioHelperCheck.problems(info: Self.goodInfo, helper: adhoc, app: adhocApp, certificate: Self.leaf).count == 2)
        // The app names a certificate and the helper does not.
        #expect(AudioHelperCheck.problems(info: Self.goodInfo, helper: adhoc, app: app, certificate: nil).count == 1)
        var info = Self.goodInfo
        info["LSUIElement"] = false
        info["NSAudioCaptureUsageDescription"] = "Listens to the sound"
        info["CFBundleIdentifier"] = "local.other"
        #expect(AudioHelperCheck.problems(info: info, helper: Self.signature(named), app: app, certificate: Self.leaf).count == 3)
        #expect(AudioHelperCheck.problems(info: Self.goodInfo, helper: Self.signature(named, entitlements: ["com.apple.security.device.audio-input", "com.apple.security.cs.disable-library-validation"]),
                                          app: app, certificate: Self.leaf).count == 1)
        #expect(AudioHelperCheck.problems(info: Self.goodInfo, helper: Self.signature(named, runtime: false), app: app, certificate: Self.leaf).count == 1)
        #expect(AudioHelperCheck.problems(info: Self.goodInfo, helper: nil, app: app, certificate: nil) == ["the helper carries no signature that can be read"])
    }

    @Test func theCertificateIsReadFromARequirement() {
        #expect(AudioHelperCheck.certificateLeaf(in: "identifier \"a\" and certificate leaf = H\"ABCDEF01\"") == "abcdef01")
        #expect(AudioHelperCheck.certificateLeaf(in: "cdhash H\"abcdef\"") == nil && AudioHelperCheck.certificateLeaf(in: nil) == nil)
        #expect(AudioHelperCheck.certificateLeaf(in: "certificate leaf = H\"xyz\"") == nil)
    }

    /// The reader works on a signed program of the system (read only).
    @Test func aSystemProgramsSignatureIsRead() throws {
        let signature = try #require(AudioHelperCheck.signature(of: URL(fileURLWithPath: "/usr/bin/true")))
        #expect(signature.identifier == "com.apple.true" && signature.valid && signature.designatedRequirement?.isEmpty == false)
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let plain = sandbox.root.appendingPathComponent("plain.txt")
        try Data("x".utf8).write(to: plain)
        #expect(AudioHelperCheck.signature(of: plain) == nil)
    }
}
