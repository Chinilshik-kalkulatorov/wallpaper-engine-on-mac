import Foundation
import Testing
@testable import AgentCore

/// Wallpaper Engine's per-wallpaper options in `PlaybackOptions` (docs/02-architecture.md,
/// "Agent and hosts: Wallpaper Engine's per-wallpaper options"): the names of the contract's
/// table, their values and defaults, what is saved, and what an older agent or client wrote.
@Suite("Increment 6 options")
struct IncrementSixOptionsTests {
    @Test func theNewNamesHaveTheirDefaults() {
        let options = OptionChanges().resolved(defaultFPS: 30)
        #expect(!options.color && options.brightness == 50 && options.contrast == 50 && options.saturation == 50 && options.hue == 50)
        #expect(options.filter == "" && options.filterStrength == 100 && options.parallax)
        #expect(!options.colourAdjusted && !options.filterActive)
        #expect(PlaybackOptions.names == ["volume", "rate", "scaling", "background", "flip", "fps", "color", "brightness", "contrast",
                                          "saturation", "hue", "filter", "filterStrength", "parallax",
                                          "audio", "position", "panX", "panY", "zoom"], "the last five are round 2 of 1.0.0")
        #expect(PlaybackOptions.rateRange == 0.1...4)
    }

    @Test func everyNewNameIsReadAndChecked() throws {
        let changes = try OptionChanges.parse(["color": true, "brightness": 100, "contrast": 0, "saturation": 12.5, "hue": 75,
                                               "filter": "lutx32_daisy", "filterStrength": 40, "parallax": false, "rate": 0.1]).get()
        #expect(changes == OptionChanges(rate: 0.1, color: true, brightness: 100, contrast: 0, saturation: 12.5, hue: 75,
                                         filter: "lutx32_daisy", filterStrength: 40, parallax: false))
        #expect(changes.names == ["rate", "color", "brightness", "contrast", "saturation", "hue", "filter", "filterStrength", "parallax"])
        #expect(try OptionChanges.parse(["filter": ""]).get().filter == "", "\"\" is no filter")

        func refused(_ object: [String: Any]) -> String? {
            if case .failure(let failure) = OptionChanges.parse(object) { return failure.code == .invalidProperty ? failure.message : "code \(failure.code)" }
            return nil
        }
        #expect(refused(["rate": 0.09]) == "option \"rate\" takes a number from 0.1 to 4, not 0.09")
        #expect(refused(["color": "yes"]) == "option \"color\" takes true or false, not \"yes\"")
        #expect(refused(["color": 1]) != nil, "a number is not a switch")
        #expect(refused(["parallax": "on"]) != nil)
        #expect(refused(["brightness": 101]) == "option \"brightness\" takes a number from 0 to 100, not 101")
        #expect(refused(["hue": -1]) != nil && refused(["saturation": "50"]) != nil && refused(["filterStrength": 200]) != nil)
        #expect(refused(["contrast": true]) != nil, "a switch is not a number")
        for name in ["../lut", "a/b", ".", "..", String(repeating: "a", count: 65), "a b", "lut.tex/..", "é"] {
            #expect(refused(["filter": name])?.hasPrefix("option \"filter\" takes") == true, "\(name)")
        }
        #expect(refused(["filter": 3]) != nil)
        #expect(try OptionChanges.parse(["filter": String(repeating: "a", count: 64)]).get().filter?.count == 64)
    }

    @Test func aResetAndAMergeTreatTheNewNamesLikeTheOld() throws {
        let saved = OptionChanges(color: true, brightness: 80, filter: "neutral", parallax: false)
        let reset = try OptionChanges.parse(["brightness": NSNull(), "filter": NSNull(), "hue": 30]).get()
        let merged = reset.merged(over: saved)
        #expect(merged == OptionChanges(color: true, hue: 30, parallax: false))
        #expect(merged.resolved(defaultFPS: 30).brightness == 50 && merged.resolved(defaultFPS: 30).filter == "")
    }

    @Test func theNamesThatChangedIncludeTheNewOnes() {
        let before = OptionChanges().resolved(defaultFPS: 30)
        let after = OptionChanges(color: true, hue: 75, filterStrength: 10, parallax: false).resolved(defaultFPS: 30)
        #expect(PlaybackOptions.differences(before, after) == ["color", "hue", "filterStrength", "parallax"])
        #expect(after.colourAdjusted && !after.filterActive)
        #expect(!OptionChanges(color: true).resolved(defaultFPS: 30).colourAdjusted, "50 everywhere changes nothing")
        #expect(!OptionChanges(brightness: 90).resolved(defaultFPS: 30).colourAdjusted, "the sliders are not in force without color")
        #expect(!OptionChanges(filter: "neutral", filterStrength: 0).resolved(defaultFPS: 30).filterActive)
    }

    /// What is saved round-trips, and what an agent before increment 6 saved or sent still reads.
    @Test func whatIsSavedAndWhatOlderAgentsWroteIsRead() throws {
        let changes = OptionChanges(volume: 0.5, color: true, saturation: 0, filter: "neutral", parallax: false)
        let data = try JSONEncoder().encode(changes)
        #expect(try JSONDecoder().decode(OptionChanges.self, from: data) == changes)
        #expect(try JSONDecoder().decode(OptionChanges.self, from: Data(#"{"volume":0.5,"fps":24}"#.utf8)) == OptionChanges(volume: 0.5, fps: 24))

        let old = #"{"volume":1,"rate":1,"scaling":"fill","background":"0 0 0","flip":false,"fps":30}"#
        let options = try JSONDecoder().decode(PlaybackOptions.self, from: Data(old.utf8))
        #expect(options == OptionChanges().resolved(defaultFPS: 30))
        let full = try JSONDecoder().decode(PlaybackOptions.self, from: try JSONEncoder().encode(changes.resolved(defaultFPS: 30)))
        #expect(full == changes.resolved(defaultFPS: 30))

        let support = try JSONDecoder().decode(OptionSupport.self, from: Data(#"{"volume":"live","rate":"none","scaling":"live","background":"live","flip":"live","fps":"none"}"#.utf8))
        #expect(support.color == .none && support.filter == .none && support.parallax == .none && support.volume == .live)
        var all = OptionSupport()
        all.setColour(.live)
        all.setFilter(.reload)
        #expect(all.reach(of: "hue") == .live && all.reach(of: "filterStrength") == .reload && all.reach(of: "parallax") == .none)
        let text = String(decoding: try JSONEncoder().encode(all), as: UTF8.self)
        #expect(text.contains(#""brightness":"live""#) && text.contains(#""filter":"reload""#) && text.contains(#""parallax":"none""#))
    }

    @Test func theClientReadsTheNewNamesOnItsCommandLine() throws {
        let invocation = try ClientInvocation.parse(["set-options", "color=true", "hue=75", "filter=lutx32_daisy", "filterStrength=40",
                                                     "parallax=false", "rate=0.1"],
                                                    currentDirectory: "/", home: "/Users/x")
        #expect(invocation.action == .request(.setOptions(options: OptionChanges(rate: 0.1, color: true, hue: 75, filter: "lutx32_daisy",
                                                                                 filterStrength: 40, parallax: false), display: nil)))
        let none = try ClientInvocation.parse(["set-options", "filter="], currentDirectory: "/", home: "/Users/x")
        #expect(none.action == .request(.setOptions(options: OptionChanges(filter: ""), display: nil)))
        #expect(throws: UsageError.self) {
            try ClientInvocation.parse(["set-options", "filter=../x"], currentDirectory: "/", home: "/Users/x")
        }
        // Through the control line and back.
        let request = ControlRequest.setOptions(options: OptionChanges(color: true, brightness: 100, filter: "", parallax: false), display: 2)
        #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
    }
}
