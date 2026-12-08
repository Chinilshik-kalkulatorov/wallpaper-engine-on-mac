import Foundation
import Testing
@testable import AgentCore

/// An item whose properties cover every type, written the way the Wallpaper Engine editor writes them.
private let projectWithProperties = #"""
{
  "type": "web", "file": "index.html", "title": "Properties",
  "general": {
    "localization": { "en-us": { "ui_tint": "Tint", "ui_low": "Low" }, "de-de": { "ui_tint": "Farbton" } },
    "properties": {
      "tint":    { "order": 0, "text": "ui_tint", "type": "color", "value": "0.5 0.25 1" },
      "speed":   { "order": 1, "text": "Speed", "type": "slider", "min": 0, "max": 10, "step": 0.5, "value": 2 },
      "free":    { "order": 2, "text": "No range", "type": "slider", "value": 1.5 },
      "glow":    { "order": 3, "text": "Glow", "type": "bool", "value": true },
      "shape":   { "order": 4, "text": "Shape", "type": "combo", "value": "circle",
                   "options": [ { "label": "Circle", "value": "circle" }, { "label": "Square", "value": "square" } ] },
      "quality": { "order": 5, "text": "Quality", "type": "combo", "value": 2,
                   "options": [ { "label": "ui_low", "value": 1 }, { "label": "Normal", "value": 2 }, { "label": "High", "value": "3" } ] },
      "caption": { "order": 6, "text": "Caption", "type": "textinput", "value": "hello" },
      "heading": { "order": 7, "text": "<b>Files</b>" },
      "picture": { "order": 8, "text": "Picture", "type": "file", "value": "" },
      "folder":  { "order": 9, "text": "Folder", "type": "directory", "mode": "fetchall" },
      "label":   { "order": 10, "text": "Only words", "type": "text" },
      "strange": { "order": 11, "text": "?", "type": "hologram", "value": 1 }
    }
  }
}
"""#

private func propertySet(_ project: String = projectWithProperties) throws -> PropertySet {
    let scratch = try Scratch()
    try scratch.write("item/project.json", project)
    try scratch.write("item/index.html", "<html></html>")
    return PropertySet(item: try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get())
}

/// The payload as a dictionary, for looking at single values.
private func decoded(_ payload: PropertyPayload) throws -> [String: [String: Any]] {
    let object = try JSONSerialization.jsonObject(with: Data(payload.json.utf8))
    return try #require(object as? [String: [String: Any]])
}

@Suite("User properties: validation")
struct PropertyValidationTests {
    /// Review of increment 5: a real web page of the stock wallpapers writes the default of a
    /// slider as "150" and of a switch as "true". The status gives the number and the flag (a
    /// client draws a slider and a switch from them); the page gets what the item wrote.
    @Test func aDefaultWrittenAsAStringIsReportedInTheTypeOfItsProperty() throws {
        let project = #"""
        {"type":"web","file":"index.html","title":"Strings","general":{"properties":{
          "bar":{"order":0,"text":"Bar","type":"slider","min":0,"max":650,"value":"150"},
          "rings":{"order":1,"text":"Rings","type":"bool","value":"true"},
          "off":{"order":2,"text":"Off","type":"bool","value":"0"},
          "one":{"order":3,"text":"One","type":"bool","value":1},
          "half":{"order":4,"text":"Half","type":"slider","min":0,"max":1,"value":"0.5"},
          "words":{"order":5,"text":"Words","type":"slider","min":0,"max":9,"value":"many"},
          "maybe":{"order":6,"text":"Maybe","type":"bool","value":"perhaps"},
          "name":{"order":7,"text":"Name","type":"textinput","value":"150"},
          "pick":{"order":8,"text":"Pick","type":"combo","value":"1","options":[{"label":"A","value":"1"},{"label":"B","value":"2"}]}}}}
        """#
        var set = try propertySet(project)
        let states = Dictionary(uniqueKeysWithValues: set.states().map { ($0.name, $0) })
        #expect(states["bar"]?.value == .number(150) && states["bar"]?.defaultValue == .number(150))
        #expect(states["rings"]?.value == .bool(true) && states["rings"]?.defaultValue == .bool(true))
        #expect(states["off"]?.value == .bool(false) && states["one"]?.value == .bool(true))
        #expect(states["half"]?.value == .number(0.5) && states["half"]?.fraction == true, "a default of 0.5 is a slider with fractions")
        #expect(states["bar"]?.fraction == false)
        // What is no number and no flag stays the text it is, and other types are not touched.
        #expect(states["words"]?.value == .string("many") && states["maybe"]?.value == .string("perhaps"))
        #expect(states["name"]?.value == .string("150") && states["pick"]?.value == .string("1"))
        // The page gets the values as the item wrote them.
        let payload = try decoded(set.payload())
        #expect(payload["bar"]?["value"] as? String == "150" && payload["rings"]?["value"] as? String == "true")
        // A value the owner sets is a number and a flag, as for any slider and switch.
        #expect(try set.apply(["bar": .number(200), "rings": .bool(false)], replacing: false).get() == ["bar", "rings"])
        let after = Dictionary(uniqueKeysWithValues: set.states().map { ($0.name, $0) })
        #expect(after["bar"]?.value == .number(200) && after["bar"]?.source == "override" && after["bar"]?.defaultValue == .number(150))
        #expect(after["rings"]?.value == .bool(false) && after["rings"]?.defaultValue == .bool(true))
    }

    @Test func declaredPropertiesAreReportedWithTypeLabelRangeAndOptions() throws {
        let states = try propertySet().states()
        #expect(states.map(\.name) == ["tint", "speed", "free", "glow", "shape", "quality", "caption", "heading", "picture", "folder", "label", "strange"])

        let tint = try #require(states.first { $0.name == "tint" })
        #expect(tint.type == "color")
        #expect(tint.label == "Tint")  // the ui_ token resolved through the item's own table
        #expect(tint.settable)
        #expect(tint.value == .string("0.5 0.25 1"))
        #expect(tint.defaultValue == .string("0.5 0.25 1"))
        #expect(tint.source == "default")

        let speed = try #require(states.first { $0.name == "speed" })
        #expect(speed.type == "slider")
        #expect(speed.min == 0)
        #expect(speed.max == 10)
        #expect(speed.step == 0.5)
        #expect(speed.value == .number(2))

        let quality = try #require(states.first { $0.name == "quality" })
        #expect(quality.type == "combo")
        #expect(quality.options == [PropertyState.Option(label: "Low", value: .number(1)),
                                    PropertyState.Option(label: "Normal", value: .number(2)),
                                    PropertyState.Option(label: "High", value: .string("3"))])

        let heading = try #require(states.first { $0.name == "heading" })
        #expect(heading.type == "group")
        #expect(!heading.settable)
        #expect(heading.value == nil)

        // Round 3 of 1.0.0 (capability `web-user-files`): a web wallpaper's file and folder take
        // a file or folder of this Mac the owner chooses; they were not settable before.
        #expect(states.first { $0.name == "picture" }?.settable == true)
        #expect(states.first { $0.name == "strange" }?.type == "hologram")
        #expect(states.first { $0.name == "strange" }?.settable == false)
    }

    @Test func acceptsValuesOfTheDeclaredType() throws {
        let set = try propertySet()
        #expect(try set.validate(name: "glow", value: .bool(false)).get().boolValue == false)
        #expect(try set.validate(name: "speed", value: .number(10)).get().doubleValue == 10)
        #expect(try set.validate(name: "speed", value: .number(0)).get().doubleValue == 0)
        #expect(try set.validate(name: "speed", value: .number(2.25)).get().doubleValue == 2.25)
        #expect(try set.validate(name: "free", value: .number(-1e9)).get().doubleValue == -1e9)
        #expect(try set.validate(name: "tint", value: .string("1 0 0.5")).get().stringValue == "1 0 0.5")
        #expect(try set.validate(name: "shape", value: .string("square")).get().stringValue == "square")
        #expect(try set.validate(name: "caption", value: .string("")).get().stringValue == "")
        #expect(try set.validate(name: "caption", value: .string("42")).get().stringValue == "42")
    }

    @Test func aChoiceIsHandedOnInTheTypeTheItemWroteIt() throws {
        let set = try propertySet()
        // Exact matches.
        #expect(try set.validate(name: "quality", value: .number(1)).get().intValue == 1)
        #expect(try set.validate(name: "quality", value: .string("3")).get().stringValue == "3")
        // The other spelling of the same choice becomes the authored one, because pages compare strictly.
        #expect(try set.validate(name: "quality", value: .string("2")).get().intValue == 2)
        #expect(try set.validate(name: "quality", value: .number(3)).get().stringValue == "3")
    }

    @Test func aColourIsWrittenOutInPlainDecimals() throws {
        let set = try propertySet()
        #expect(try set.validate(name: "tint", value: .string("  1.0   0x1p-1 5e-1 ")).get().stringValue == "1 0.5 0.5")
    }

    @Test(arguments: [
        ("glow", ControlValue.number(1), "takes true or false"),
        ("glow", .string("true"), "takes true or false"),
        ("speed", .string("3"), "takes a number"),
        ("speed", .bool(true), "takes a number"),
        ("speed", .number(10.5), "above its maximum 10"),
        ("speed", .number(-0.1), "below its minimum 0"),
        ("tint", .number(1), "takes a string \"r g b\""),
        ("tint", .string("1 0"), "three numbers from 0 to 1"),
        ("tint", .string("1 0 0 1"), "three numbers from 0 to 1"),
        ("tint", .string("255 0 0"), "three numbers from 0 to 1"),
        ("tint", .string("red"), "three numbers from 0 to 1"),
        ("tint", .string("nan 0 0"), "three numbers from 0 to 1"),
        ("tint", .string("#ff0000"), "three numbers from 0 to 1"),
        ("shape", .string("hexagon"), "has no option"),
        ("shape", .bool(true), "has no option"),
        ("quality", .number(4), "has no option"),
        ("caption", .number(42), "takes a string"),
        ("caption", .bool(false), "takes a string"),
        // Round 2 of 1.0.0: a file or a folder takes what a preset names in its own folder, and nothing else.
        // (Round 3 of 1.0.0: an absolute path of this Mac is a file or folder the owner chose for
        // a web wallpaper, taken when it is there and of the right kind.)
        ("picture", .string("C:\\Users\\someone\\far.png"), "takes a path inside the preset's own files/ folder"),
        ("picture", .string("/tmp"), "is a file and /tmp is not a regular file"),
        ("picture", .string("/no/such/driftglass/file.png"), "which does not exist"),
        ("folder", .string("/etc/hosts"), "is a folder and /etc/hosts is not a folder"),
        ("folder", .string("../up"), "takes a path inside the preset's own directories/ folder"),
        ("heading", .string("x"), "has no value that can be set"),
        ("label", .string("x"), "has no value that can be set"),
        ("strange", .number(2), "has no value that can be set"),
        ("nosuch", .number(1), "has no property named \"nosuch\""),
        ("Speed", .number(1), "has no property named \"Speed\""),
        ("", .number(1), "has no property named \"\""),
    ])
    func refusesWithTheReason(name: String, value: ControlValue, reason: String) throws {
        let set = try propertySet()
        guard case .failure(let error) = set.validate(name: name, value: value) else {
            Issue.record("\(name) = \(value.displayText) was accepted")
            return
        }
        #expect(error.description.contains(reason), "\(error.description)")
    }

    @Test func anUnknownNameListsTheNamesThatCanBeSet() throws {
        let set = try propertySet()
        guard case .failure(let error) = set.validate(name: "nosuch", value: .bool(true)) else {
            Issue.record("accepted")
            return
        }
        #expect(error.description.contains("tint, speed, free, glow, shape, quality, caption"))
        #expect(!error.description.contains("picture"))
    }

    @Test func anItemWithoutPropertiesSaysSo() throws {
        let set = try propertySet(#"{"type":"web","file":"index.html"}"#)
        #expect(set.states().isEmpty)
        guard case .failure(let error) = set.validate(name: "speed", value: .number(1)) else {
            Issue.record("accepted")
            return
        }
        #expect(error.description.contains("declares no property that can be set"))
    }
}

@Suite("User properties: values in force")
struct PropertyValueTests {
    @Test func aSetReplacesAndASetPropertiesMerges() throws {
        var set = try propertySet()
        #expect(try set.apply(["speed": .number(4), "glow": .bool(false)], replacing: true).get() == ["speed", "glow"])
        #expect(set.overrideValues == ["speed": .number(4), "glow": .bool(false)])

        // Merged: speed stays, shape is added. Only shape changed.
        #expect(try set.apply(["shape": .string("square")], replacing: false).get() == ["shape"])
        #expect(set.overrideValues == ["speed": .number(4), "glow": .bool(false), "shape": .string("square")])

        // The same value again changes nothing.
        #expect(try set.apply(["shape": .string("square")], replacing: false).get() == [])

        // A new set drops what the earlier one gave: glow and shape fall back to their defaults.
        #expect(try set.apply(["speed": .number(4)], replacing: true).get() == ["glow", "shape"])
        #expect(set.overrideValues == ["speed": .number(4)])

        let states = set.states()
        #expect(states.first { $0.name == "speed" }?.value == .number(4))
        #expect(states.first { $0.name == "speed" }?.source == "override")
        #expect(states.first { $0.name == "glow" }?.value == .bool(true))
        #expect(states.first { $0.name == "glow" }?.source == "default")
    }

    @Test func oneRefusedValueChangesNothing() throws {
        var set = try propertySet()
        _ = try set.apply(["speed": .number(4)], replacing: true).get()
        let before = set
        guard case .failure(let error) = set.apply(["glow": .bool(false), "speed": .number(11), "caption": .string("x")], replacing: false) else {
            Issue.record("accepted")
            return
        }
        #expect(error.description.contains("above its maximum"))
        #expect(set == before)
        // Also for a set: the overrides of the wallpaper that is showing are untouched.
        guard case .failure = set.apply(["nosuch": .number(1)], replacing: true) else {
            Issue.record("accepted")
            return
        }
        #expect(set == before)
    }

    @Test func savedValuesTheItemNoLongerAcceptsAreSkippedAndNoted() throws {
        var set = try propertySet()
        set.restore(["speed": .number(3), "gone": .number(1), "shape": .string("hexagon"), "glow": .bool(false)])
        #expect(set.overrideValues == ["speed": .number(3), "glow": .bool(false)])
        #expect(set.issues.count == 2)
        #expect(set.issues.allSatisfy { $0.hasPrefix("saved value: ") })
    }

    @Test func thePayloadIsThePropertyObjectOfTheItemWithTheValueInForce() throws {
        var set = try propertySet()
        let all = try decoded(set.payload())
        #expect(set.payload().names == ["tint", "speed", "free", "glow", "shape", "quality", "caption", "heading", "picture", "folder", "label", "strange"])
        // Untouched properties are exactly what project.json holds.
        #expect(all["speed"]?["value"] as? Int == 2)
        #expect(all["speed"]?["type"] as? String == "slider")
        #expect(all["speed"]?["max"] as? Int == 10)
        #expect(all["tint"]?["text"] as? String == "ui_tint")
        #expect(all["heading"]?["text"] as? String == "<b>Files</b>")
        #expect(all["heading"]?["value"] == nil)

        _ = try set.apply(["speed": .number(7.5), "glow": .bool(false), "tint": .string("1 0 0"), "quality": .string("1"),
                           "caption": .string("line\u{2028}break \"quoted\" </script>")], replacing: true).get()
        let changed = try decoded(set.payload(names: ["speed", "glow", "tint", "quality", "caption"]))
        #expect(Set(changed.keys) == ["speed", "glow", "tint", "quality", "caption"])
        #expect(changed["speed"]?["value"] as? Double == 7.5)
        #expect(changed["glow"]?["value"] as? Bool == false)
        #expect(changed["tint"]?["value"] as? String == "1 0 0")
        // The number the item wrote, not the string that came over the socket.
        #expect(changed["quality"]?["value"] as? Int == 1)
        #expect(changed["quality"]?["value"] is String == false)
        #expect(changed["caption"]?["value"] as? String == "line\u{2028}break \"quoted\" </script>")
        // The rest of the object is kept.
        #expect(changed["speed"]?["min"] as? Int == 0)
        #expect((changed["quality"]?["options"] as? [Any])?.count == 3)

        // The line separator is escaped, so the text can be put into a script as it is.
        #expect(!set.payload().json.contains("\u{2028}"))
        #expect(!set.payload().json.contains("\n"))
    }

    @Test func thePayloadKeepsTheOrderOfTheItem() throws {
        let set = try propertySet()
        let json = set.payload(names: ["caption", "tint", "glow"]).json
        let tint = try #require(json.range(of: "\"tint\""))
        let glow = try #require(json.range(of: "\"glow\""))
        let caption = try #require(json.range(of: "\"caption\""))
        #expect(tint.lowerBound < glow.lowerBound)
        #expect(glow.lowerBound < caption.lowerBound)
        #expect(set.payload(names: []).json == "{}")
        #expect(set.payload(names: ["nosuch"]).isEmpty)
    }
}

@Suite("Property values on the wire")
struct ControlValueTests {
    @Test func encodesAsBareJSONScalars() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let values: [String: ControlValue] = ["a": .bool(true), "b": .number(3), "c": .number(2.5), "d": .string("1 0 0")]
        #expect(String(decoding: try encoder.encode(values), as: UTF8.self) == #"{"a":true,"b":3,"c":2.5,"d":"1 0 0"}"#)
    }

    @Test func decodesWithoutMixingBooleansAndNumbers() throws {
        let decoded = try JSONDecoder().decode([String: ControlValue].self, from: Data(#"{"a":true,"b":1,"c":0,"d":"true","e":-2.5e3}"#.utf8))
        #expect(decoded == ["a": .bool(true), "b": .number(1), "c": .number(0), "d": .string("true"), "e": .number(-2500)])
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode([String: ControlValue].self, from: Data(#"{"a":null}"#.utf8))
        }
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode([String: ControlValue].self, from: Data(#"{"a":[1]}"#.utf8))
        }
    }

    @Test func displayText() {
        #expect(ControlValue.bool(false).displayText == "false")
        #expect(ControlValue.number(3).displayText == "3")
        #expect(ControlValue.number(0.25).displayText == "0.25")
        #expect(ControlValue.string("a b").displayText == "\"a b\"")
    }
}
