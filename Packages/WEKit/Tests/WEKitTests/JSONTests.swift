import Foundation
import Testing
@testable import WEKit

@Suite struct JSONTests {
    @Test func keepsKeyOrderAndNumberTypes() throws {
        let value = try JSONValue.parse(#"{"zeta": 1, "alpha": 2.5, "mid": true, "id": 3012345678901234567, "s": "x", "n": null}"#)
        let object = try #require(value.objectValue)
        #expect(object.keys == ["zeta", "alpha", "mid", "id", "s", "n"])
        #expect(value["zeta"] == .int(1))
        #expect(value["alpha"] == .double(2.5))
        #expect(value["mid"] == .bool(true))
        // A 64-bit id must survive exactly; a Double would round it.
        #expect(value["id"].intValue == 3_012_345_678_901_234_567)
        #expect(value["s"].stringValue == "x")
        #expect(value["n"].isNull)
        #expect(value["missing"].isNull)
        #expect(value["zeta"]["deeper"].isNull)
    }

    @Test func toleratesCommentsTrailingCommasAndPadding() throws {
        let text = """
            // a line comment
            {
              "a": [1, 2, 3,], /* a block
              comment */
              "b": {"c": "d",},
            }\u{0}\u{0}
            """
        let value = try JSONValue.parse(text)
        #expect(value["a"].arrayValue?.count == 3)
        #expect(value["b"]["c"].stringValue == "d")
    }

    @Test func readsByteOrderMarksAndUTF16() throws {
        var utf8 = Data([0xEF, 0xBB, 0xBF])
        utf8.append(Data(#"{"title": "Привет"}"#.utf8))
        #expect(try JSONValue.parse(utf8)["title"].stringValue == "Привет")

        var utf16 = Data([0xFF, 0xFE])
        utf16.append(try #require(#"{"title": "日本"}"#.data(using: .utf16LittleEndian)))
        #expect(try JSONValue.parse(utf16)["title"].stringValue == "日本")
    }

    @Test func decodesEscapes() throws {
        let value = try JSONValue.parse(#"{"a": "line\nbreak \"q\" \u00e9 \ud83d\ude00 C:\dir \ud800 end"}"#)
        #expect(value["a"].stringValue == "line\nbreak \"q\" \u{E9} \u{1F600} C:\\dir \u{FFFD} end")
    }

    @Test func rawControlCharactersInsideStringsAreKept() throws {
        let value = try JSONValue.parse("{\"a\": \"tab\there\"}")
        #expect(value["a"].stringValue == "tab\there")
    }

    @Test func repeatedKeyKeepsFirstPositionAndLastValue() throws {
        let value = try JSONValue.parse(#"{"a": 1, "b": 2, "a": 3}"#)
        #expect(value.objectValue?.keys == ["a", "b"])
        #expect(value["a"] == .int(3))
    }

    @Test(arguments: [
        "", "   ", "{", "[1, 2", #"{"a" 1}"#, #"{"a": }"#, #"{"a": 1} x"#, #"{a: 1}"#, #"{"a": tru}"#, #"["unterminated]"#,
        "/* open comment", "-", "1.2.3", #"{"a": "\u12"}"#, "nul",
    ])
    func rejectsWhatIsNotJSON(text: String) {
        #expect(errorKind { _ = try JSONValue.parse(text) } == "json")
    }

    @Test func nestingIsLimited() {
        let deep = String(repeating: "[", count: 100_000)
        #expect(errorKind { _ = try JSONValue.parse(deep) } == "limitExceeded")
        func nested(_ depth: Int) -> String { String(repeating: "[", count: depth) + String(repeating: "]", count: depth) }
        #expect(errorKind { _ = try JSONValue.parse(nested(JSONValue.maximumNestingDepth)) } == "none")
        #expect(errorKind { _ = try JSONValue.parse(nested(JSONValue.maximumNestingDepth + 1)) } == "limitExceeded")
        // Objects count like arrays.
        let objects = String(repeating: #"{"a":"#, count: JSONValue.maximumNestingDepth + 1) + "1" + String(repeating: "}", count: JSONValue.maximumNestingDepth + 1)
        #expect(errorKind { _ = try JSONValue.parse(objects) } == "limitExceeded")
    }

    @Test func theNumberOfValuesIsLimited() throws {
        // The tree costs far more memory than the text, so the count of values is bounded, not only
        // the bytes: 2 MiB of "0," would otherwise become a tree of about 65 MB.
        let limit = JSONValue.maximumValueCount
        func zeros(_ count: Int) -> Data {
            var text = [UInt8]()
            text.reserveCapacity(count * 2 + 2)
            text.append(UInt8(ascii: "["))
            for index in 0..<count {
                if index > 0 { text.append(UInt8(ascii: ",")) }
                text.append(UInt8(ascii: "0"))
            }
            text.append(UInt8(ascii: "]"))
            return Data(text)
        }
        // The array itself is one value.
        #expect(try JSONValue.parse(zeros(limit - 1)).arrayValue?.count == limit - 1)
        #expect(errorKind { _ = try JSONValue.parse(zeros(limit)) } == "limitExceeded")
        // Members of objects and nested containers count too.
        let members = "{" + (0..<1000).map { "\"k\($0)\": [0, [1]]" }.joined(separator: ",") + "}"
        #expect(errorKind { _ = try JSONValue.parse(members) } == "none")
    }

    @Test func theByteLimitsApplyBeforeAnythingIsParsed() {
        let padding = Data(repeating: 0x20, count: JSONValue.maximumDocumentBytes + 1)
        #expect(errorKind { _ = try JSONValue.parse(padding) } == "limitExceeded")
        #expect(errorKind { _ = try Project(data: padding.prefix(Project.maximumProjectBytes + 1)) } == "limitExceeded")
        // At the limit the text is read: only blanks, so it is empty JSON, not too large.
        #expect(errorKind { _ = try Project(data: padding.prefix(Project.maximumProjectBytes)) } == "json")
    }

    @Test func theDeepestDocumentFitsASmallStack() throws {
        // The parser, the writer and == recurse once per level. A document at the nesting limit must
        // not overflow the 512 KiB stack of a secondary thread, in a debug build either.
        func nested(_ depth: Int) -> String {
            var text = ""
            for level in 0..<depth { text += level % 2 == 0 ? #"{"a":"# : "[" }
            text += "1"
            for level in (0..<depth).reversed() { text += level % 2 == 0 ? "}" : "]" }
            return text
        }
        let depth = JSONValue.maximumNestingDepth
        let data = Data(nested(depth).utf8)
        // A project whose property default is nested to the limit: four levels lie above it.
        let head = #"{"type": "video", "file": "a.mp4", "general": {"properties": {"p": {"type": "combo", "value": "#
        let project = Data((head + nested(depth - 4) + "}}}}").utf8)
        let tooDeep = Data((head + nested(depth - 3) + "}}}}").utf8)
        let outcome = onThread(stackSize: 512 * 1024) { () -> String in
            guard let first = try? JSONValue.parse(data), let second = try? JSONValue.parse(data) else { return "no parse" }
            guard first == second else { return "not equal" }
            guard let again = try? JSONValue.parse(first.serialized()), again == first else { return "no round trip" }
            guard (try? JSONValue.parse(first.serialized(pretty: false, sortedKeys: true))) == first else { return "no compact round trip" }
            guard let parsed = try? Project(data: project), parsed.properties.first?.rawDefault.objectValue != nil else { return "no project" }
            if (try? Project(data: tooDeep)) != nil { return "the limit did not apply" }
            return "ok"
        }
        #expect(outcome == "ok")
    }

    @Test func looseAccessors() throws {
        let value = try JSONValue.parse(#"{"n": "12.5", "b": "true", "one": 1, "f": 0.25, "whole": 3.0}"#)
        #expect(value["n"].doubleValue == nil)
        #expect(value["n"].looseDouble == 12.5)
        #expect(value["b"].looseBool == true)
        #expect(value["one"].looseBool == true)
        #expect(value["f"].looseString == "0.25")
        #expect(value["whole"].looseString == "3")
        #expect(value["whole"].intValue == 3)
        #expect(value["f"].intValue == nil)
    }

    @Test func charactersThatAreUnsafeToPrintAreEscapedWithoutLoss() throws {
        let text = "a\u{1B}b\u{7F}c\u{85}d\u{2028}e\u{2029}f\u{202E}g\u{2066}h\u{2069}i\nj"
        let written = JSONValue.object(JSONObject([(text, .string(text))])).serialized(pretty: false)
        #expect(!written.unicodeScalars.contains { $0.value < 0x20 || ($0.value >= 0x7F && $0.value <= 0x9F) || ($0.value >= 0x2028 && $0.value <= 0x202E) || ($0.value >= 0x2066 && $0.value <= 0x2069) })
        #expect(written.contains("\\u202e"))
        #expect(try JSONValue.parse(written)[text].stringValue == text)
        // Text that is safe stays readable.
        #expect(JSONValue.string("Привет 你好 \u{1F600}").serialized() == "\"Привет 你好 \u{1F600}\"")
    }

    @Test func serializationRoundTrips() throws {
        let original = try JSONValue.parse(#"{"b": [1, 2.5, "x\n\"y\"", null, true, {}], "a": {"k": []}, "id": 9007199254740993}"#)
        for pretty in [true, false] {
            let again = try JSONValue.parse(original.serialized(pretty: pretty))
            #expect(again == original)
        }
        #expect(original.serialized(pretty: false, sortedKeys: true).hasPrefix(#"{"a":"#))
        // Control characters, DEL and the C1 range are written as escapes and read back unchanged.
        let controls = JSONValue.string("a\u{1B}b\u{7F}c\u{9B}d\u{0}e\té")
        #expect(controls.serialized() == #""a\u001bb\u007fc\u009bd\u0000e\té""#)
        #expect(try JSONValue.parse(controls.serialized()) == controls)
    }
}
