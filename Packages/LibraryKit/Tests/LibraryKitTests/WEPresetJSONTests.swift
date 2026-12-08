import Foundation
import Testing
import WEKit
@testable import LibraryKit

// «Поделиться JSON'ом» in Wallpaper Engine's own form (round 2 of 1.0.0): one flat object with
// its key names, Base64 on copy; Driftglass's own document of before is still read.

@Suite struct WEPresetJSONTests {
    static let everyOption = PlaybackOptions(rate: 0.7, scaling: "stretch", background: "0 0 0", flip: true, fps: 30, color: true, brightness: 60, contrast: 55,
                                             saturation: 40.5, hue: 50, filter: "lutx32_dusk", filterStrength: 70, parallax: false, audio: true, position: 25,
                                             panX: 10, panY: 90, zoom: 150)

    @Test func theFlatObjectUsesWallpaperEnginesKeyNames() throws {
        let written = WEPresetJSON.encode(properties: ["schemecolor": .string("0.2 0.4 1"), "speed": .number(3), "clouds": .bool(true), "label": .string("Вечер")],
                                          order: ["speed", "clouds"], volume: 0.4, options: Self.everyOption)
        let object = try #require(try JSONValue.parse(written.json).objectValue)
        // The wallpaper's own values first, in the order asked for, the rest by name; then the built-in rows.
        #expect(object.keys == ["speed", "clouds", "label", "schemecolor", "volume", "rate", "cameraparallax", "audioprocessing", "alignment",
                                "alignmentposition", "alignmentx", "alignmenty", "alignmentz", "alignmentfliph", "wcc_v", "wcc_amt", "wec_e", "wec_brs",
                                "wec_sa", "wec_con", "wec_hue"])
        #expect(object["speed"] == .int(3) && object["clouds"] == .bool(true) && object["label"] == .string("Вечер") && object["schemecolor"] == .string("0.2 0.4 1"))
        // Percentages as Wallpaper Engine writes them: whole numbers stay whole.
        #expect(object["volume"] == .int(40) && object["rate"] == .int(70) && object["cameraparallax"] == .bool(false) && object["audioprocessing"] == .bool(true))
        #expect(object["alignment"] == .int(2) && object["alignmentposition"] == .int(25) && object["alignmentx"] == .int(10) && object["alignmenty"] == .int(90))
        #expect(object["alignmentz"] == .int(150) && object["alignmentfliph"] == .bool(true) && object["wcc_v"] == .string("lutx32_dusk") && object["wcc_amt"] == .int(70))
        #expect(object["wec_e"] == .bool(true) && object["wec_brs"] == .int(60) && object["wec_sa"] == .double(40.5) && object["wec_con"] == .int(55) && object["wec_hue"] == .int(50))
        // What has no row in Wallpaper Engine is named, not written.
        #expect(written.notWritten == ["background", "fps"])
        // With indentation, as its sheet shows it.
        #expect(written.json.hasPrefix("{\n") && written.json.contains("\n  \"speed\": 3") && !written.json.contains("driftglass"))

        // Reading it back gives the same values.
        let read = try WEPresetJSON.decode(written.json)
        var expected = Self.everyOption
        expected.background = nil
        expected.fps = nil
        #expect(read.format == .wallpaperEngine && !read.wasBase64 && read.options == expected && read.volume == 0.4 && read.skipped.isEmpty)
        #expect(read.properties == ["schemecolor": .string("0.2 0.4 1"), "speed": .number(3), "clouds": .bool(true), "label": .string("Вечер")])
        #expect(read.propertyOrder == ["speed", "clouds", "label", "schemecolor"])
    }

    @Test func alignmentOneAndFourAreNamedNotCarried() throws {
        // The scalings whose number is not settled are not written…
        #expect(WEPresetJSON.encode(properties: [:], volume: nil, options: PlaybackOptions(scaling: "fit")).notWritten == ["scaling fit"])
        #expect(WEPresetJSON.encode(properties: [:], volume: nil, options: PlaybackOptions(scaling: "free", zoom: 120)).notWritten == ["scaling free"])
        #expect(try JSONValue.parse(WEPresetJSON.encode(properties: [:], volume: nil, options: PlaybackOptions(scaling: "free", zoom: 120)).json) == ["alignmentz": 120])
        for (scaling, number) in [("fill", 0), ("stretch", 2), ("center", 3)] {
            let written = WEPresetJSON.encode(properties: [:], volume: nil, options: PlaybackOptions(scaling: scaling))
            #expect(try JSONValue.parse(written.json) == ["alignment": .int(Int64(number))] && written.notWritten.isEmpty)
            #expect(try WEPresetJSON.decode(written.json).options.scaling == scaling)
        }
        // …and 1 and 4 in a text are named and skipped; the rest of the text is taken.
        for number in [1, 4] {
            let read = try WEPresetJSON.decode("{\"alignment\": \(number), \"alignmentx\": 30, \"rate\": 120}")
            #expect(read.options == PlaybackOptions(rate: 1.2, panX: 30) && read.skipped.map(\.key) == ["alignment"])
            #expect(read.skipped[0].reason.contains("named, not carried"))
        }
        #expect(try WEPresetJSON.decode("{\"alignment\": 9}").skipped.map(\.key) == ["alignment"])
    }

    @Test func copyIsBase64AndPasteTakesBoth() throws {
        let written = WEPresetJSON.encode(properties: ["название": .string("Тихий вечер"), "speed": .number(0.25)], volume: 0.5, options: PlaybackOptions(rate: 1))
        let copied = WEPresetJSON.base64(written.json)
        #expect(copied.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+/=".contains($0)) })
        #expect(Data(base64Encoded: copied) == Data(written.json.utf8))
        let pasted = try WEPresetJSON.decode("  \(copied)\n")
        #expect(pasted.wasBase64 && pasted.properties == ["название": .string("Тихий вечер"), "speed": .number(0.25)] && pasted.volume == 0.5 && pasted.options.rate == 1)
        // Base64 broken over lines, and without its padding.
        let lines = stride(from: 0, to: copied.count, by: 20).map { String(copied.dropFirst($0).prefix(20)) }.joined(separator: "\r\n")
        #expect(try WEPresetJSON.decode(lines).properties.count == 2)
        #expect(try WEPresetJSON.decode(String(copied.reversed().drop { $0 == "=" }.reversed())).properties.count == 2)
        // What Wallpaper Engine's own btoa writes: the code units of a Latin-1 text.
        let latin = Data("{\"caf\u{E9}\": true, \"rate\": 50}".unicodeScalars.map { UInt8($0.value) }).base64EncodedString()
        let fromWindows = try WEPresetJSON.decode(latin)
        #expect(fromWindows.wasBase64 && fromWindows.properties == ["caf\u{E9}": .bool(true)] && fromWindows.options.rate == 0.5)
        // A byte order mark in front of the JSON is not part of it.
        #expect(try WEPresetJSON.decode("\u{FEFF}{\"rate\": 100}").options.rate == 1)
    }

    @Test func aPropertyOfTheWallpaperWinsOverABuiltInRowOfTheSameName() throws {
        // The wallpaper declares a property called volume: it is written as the property, and the row is not.
        let written = WEPresetJSON.encode(properties: ["volume": .number(3)], volume: 0.8, options: PlaybackOptions(rate: 2))
        #expect(try JSONValue.parse(written.json) == ["volume": 3, "rate": 200])
        let known = try WEPresetJSON.decode(written.json, declared: ["volume"])
        #expect(known.properties == ["volume": .number(3)] && known.volume == nil && known.options.rate == 2)
        // Without the declaration the name is the built-in row's.
        let unknown = try WEPresetJSON.decode(written.json)
        #expect(unknown.properties.isEmpty && unknown.volume == 0.03)
    }

    @Test func valuesThatDoNotFitAreSkippedAndNamed() throws {
        let text = """
            {"rate": 5000, "volume": "80", "wec_brs": -1, "wcc_v": "../../etc/passwd", "wcc_amt": 101, "cameraparallax": "maybe", "alignmentz": 0,
             "list": [1, 2], "nested": {"a": 1}, "nothing": null, "": 1, "fine": "yes", "wec_e": 1, "audioprocessing": "false", "wec_hue": "12.5"}
            """
        let read = try WEPresetJSON.decode(text)
        #expect(read.volume == 0.8 && read.options == PlaybackOptions(color: true, hue: 12.5, audio: false) && read.properties == ["fine": .string("yes")])
        #expect(Set(read.skipped.map(\.key)) == ["rate", "wec_brs", "wcc_v", "wcc_amt", "cameraparallax", "alignmentz", "list", "nested", "nothing", ""])
        // A text value longer than a property takes; a name longer than a name may be.
        let long = "{\"big\": \"\(String(repeating: "x", count: 5000))\", \"\(String(repeating: "k", count: 201))\": 1, \"ok\": 2}"
        let cut = try WEPresetJSON.decode(long)
        #expect(cut.properties == ["ok": .number(2)] && cut.skipped.count == 2)
        // The filter: "" is «Нет».
        #expect(try WEPresetJSON.decode("{\"wcc_v\": \"\", \"wcc_amt\": 0}").options == PlaybackOptions(filter: "", filterStrength: 0))
    }

    @Test func hostileTextIsRefusedCleanly() {
        func error(_ text: String) -> WEPresetJSON.ReadError? {
            do {
                _ = try WEPresetJSON.decode(text)
                return nil
            } catch {
                return error
            }
        }
        #expect(error("") == .notJSON && error("   ") == .notJSON && error("hello") == .notJSON && error("{\"a\": ") == .notJSON)
        #expect(error("[1, 2]") == .notJSON && error("12") == .notJSON)
        #expect(error("{\"a\": 1} trailing") == .notJSON)
        // Base64 of something that is not an object.
        #expect(error(Data("[1,2,3]".utf8).base64EncodedString()) == .notJSON && error(Data([0xFF, 0xFE, 0x00, 0x01]).base64EncodedString()) == .notJSON)
        #expect(error("====") == .notJSON && error("!!!!") == .notJSON)
        // Too large, as text and behind Base64.
        let big = "{\"a\": \"" + String(repeating: "x", count: WEPresetJSON.maximumBytes) + "\"}"
        #expect(error(big) == .tooLarge(bytes: big.utf8.count))
        // Too deep.
        let deep = "{\"a\": " + String(repeating: "[", count: 9) + String(repeating: "]", count: 9) + "}"
        #expect(error(deep) == .tooDeep)
        #expect(error("{\"a\": " + String(repeating: "[", count: 50_000) + "}") == .tooDeep)
        // Brackets inside a text are not nesting.
        #expect(error("{\"a\": \"[[[[[[[[[[[[\\\"[[[\"}") == nil)
        // Too many values.
        let many = "{" + (0..<600).map { "\"p\($0)\": \($0)" }.joined(separator: ",") + "}"
        #expect(error(many) == .tooManyValues(600))
        let most = "{" + (0..<500).map { "\"p\($0)\": \($0)" }.joined(separator: ",") + ",\"rate\": 100}"
        #expect(error(most) == nil)
        // Every error has words.
        for failure in [WEPresetJSON.ReadError.tooLarge(bytes: 1), .tooDeep, .notJSON, .notAnObject, .tooManyValues(1), .unknownVersion("2"), .wrongType(field: "x"), .optionRefused("y")] {
            #expect(!failure.description.isEmpty)
        }
    }

    @Test func driftglassOwnDocumentIsStillRead() throws {
        let document = """
            {
              "format": "driftglass-preset",
              "version": 1,
              "name": "Вечер",
              "wallpaper": {"title": "Ночное небо", "kind": "scene", "workshopId": "2900000001"},
              "properties": {"schemecolor": "0.2 0.4 1", "speed": 3, "clouds": true},
              "options": {"rate": 0.5, "color": true, "brightness": 60, "filter": "lutx32_daisy", "volume": 0.4, "scaling": "fit", "fps": 24,
                          "background": "0.1 0.2 0.3", "flip": false, "parallax": true, "futureOption": 7, "zoom": 120, "audio": false}
            }
            """
        let read = try WEPresetJSON.decode(document)
        #expect(read.format == .driftglass && read.name == "Вечер" && read.wallpaperTitle == "Ночное небо" && read.wallpaperKind == "scene" && read.workshopID == "2900000001")
        #expect(read.properties == ["schemecolor": .string("0.2 0.4 1"), "speed": .number(3), "clouds": .bool(true)])
        #expect(read.options == PlaybackOptions(rate: 0.5, scaling: "fit", background: "0.1 0.2 0.3", flip: false, fps: 24, color: true, brightness: 60,
                                                filter: "lutx32_daisy", parallax: true, audio: false, zoom: 120))
        #expect(read.volume == 0.4 && read.skipped.map(\.key) == ["futureOption"])
        // Also behind Base64.
        #expect(try WEPresetJSON.decode(WEPresetJSON.base64(document)).name == "Вечер")
        // Strict, as the window's reader was.
        func error(_ change: (String) -> String) -> WEPresetJSON.ReadError? {
            do {
                _ = try WEPresetJSON.decode(change(document))
                return nil
            } catch {
                return error
            }
        }
        #expect(error { $0.replacingOccurrences(of: "\"version\": 1", with: "\"version\": 2") } == .unknownVersion("2"))
        #expect(error { $0.replacingOccurrences(of: "\"version\": 1,", with: "") } == .unknownVersion("—"))
        #expect(error { $0.replacingOccurrences(of: "\"version\": 1", with: "\"version\": true") } == .unknownVersion("true"))
        #expect(error { $0.replacingOccurrences(of: "\"rate\": 0.5", with: "\"rate\": 50") } == .optionRefused("rate"))
        #expect(error { $0.replacingOccurrences(of: "\"scaling\": \"fit\"", with: "\"scaling\": \"cover\"") } == .optionRefused("scaling"))
        #expect(error { $0.replacingOccurrences(of: "\"fps\": 24", with: "\"fps\": 24.5") } == .optionRefused("fps"))
        #expect(error { $0.replacingOccurrences(of: "\"speed\": 3", with: "\"speed\": [3]") } == .wrongType(field: "properties.speed"))
        #expect(error { $0.replacingOccurrences(of: "\"name\": \"Вечер\"", with: "\"name\": 5") } == .wrongType(field: "name"))
        #expect(error { $0.replacingOccurrences(of: "\"workshopId\": \"2900000001\"", with: "\"workshopId\": \"../x\"") } == .wrongType(field: "wallpaper.workshopId"))
        #expect(error { $0.replacingOccurrences(of: "{\"title\"", with: "[{\"title\"").replacingOccurrences(of: "\"2900000001\"}", with: "\"2900000001\"}]") } == .wrongType(field: "wallpaper"))
        // Another format word is not this document: it reads as a flat object with a property called format.
        let other = try WEPresetJSON.decode("{\"format\": \"something-else\", \"rate\": 100}")
        #expect(other.format == .wallpaperEngine && other.properties == ["format": .string("something-else")] && other.options.rate == 1)
    }

    @Test func theTwentyFiveImageFilters() {
        #expect(WEImageFilters.numbered.count == 25 && WEImageFilters.numbered.map(\.number) == Array(1...25))
        #expect(Set(WEImageFilters.numbered.map(\.stem)).count == 25 && WEImageFilters.numbered.allSatisfy { PlaybackOptions.isFilterName($0.stem) && !$0.russianName.isEmpty })
        #expect(WEImageFilters.numbered.first == WEImageFilters.Entry(number: 1, stem: "k23_b", russianName: "Яркий контраст"))
        #expect(WEImageFilters.numbered.last == WEImageFilters.Entry(number: 25, stem: "gamebob_2", russianName: "Ретроигры"))
        #expect(WEImageFilters.entry(stem: "LUTX32_Dusk")?.number == 9 && WEImageFilters.entry(stem: "warm") == nil)
    }
}
