import Foundation
import SceneHostKit
import Testing

/// Review finding: a short line nested a few hundred levels deep overflowed the 512 KiB stack of a
/// dispatch worker thread (SIGBUS) in the JSON parser of either side. Lines deeper than
/// `SceneHostProtocolVersion.maximumNestingDepth` are now refused before anything recurses.
@Suite struct NestingTests {
    static let limit = SceneHostProtocolVersion.maximumNestingDepth

    /// `{"type":"log","level":"info","text":"x","extra":[[...]]}`: the line's own object plus
    /// `arrays` levels of arrays.
    static func logLine(arrays: Int) -> String {
        #"{"type":"log","level":"info","text":"x","extra":"# + String(repeating: "[", count: arrays)
            + String(repeating: "]", count: arrays) + "}"
    }

    static func setPropertiesLine(arrays: Int) -> String {
        #"{"seq":7,"type":"setProperties","properties":{"a":"# + String(repeating: "[", count: arrays)
            + String(repeating: "]", count: arrays) + "}}"
    }

    @Test func theTextScanCountsBracketsOutsideStringsOnly() {
        #expect(JSONValue.nestingDepth(ofText: Data("1".utf8)) == 0)
        #expect(JSONValue.nestingDepth(ofText: Data("[]".utf8)) == 1)
        #expect(JSONValue.nestingDepth(ofText: Data(#"{"a":[{"b":[]}]}"#.utf8)) == 4)
        #expect(JSONValue.nestingDepth(ofText: Data(#"{"a":"[[[[{{{{"}"#.utf8)) == 1)
        #expect(JSONValue.nestingDepth(ofText: Data(#"{"a":"\"[[[[\\"}"#.utf8)) == 1, "escaped quotes do not end the string")
        #expect(JSONValue.nestingDepth(ofText: Data(String(repeating: "[", count: 100_000).utf8), stoppingAbove: 64) == 65)
    }

    @Test func depthAtTheLimitParsesAndOneMoreDoesNot() throws {
        // The line's object is one level, so `limit - 1` arrays reach the limit exactly.
        let atLimit = try ProtocolCodec.decodeEvent(Self.logLine(arrays: Self.limit - 1))
        #expect(atLimit == .log(level: .info, text: "x"))
        #expect(throws: ProtocolError.nestedTooDeeply) { try ProtocolCodec.decodeEvent(Self.logLine(arrays: Self.limit)) }
        #expect(JSONValue.parse(String(repeating: "[", count: 64) + String(repeating: "]", count: 64)) != nil)
        #expect(JSONValue.parse(String(repeating: "[", count: 65) + String(repeating: "]", count: 65)) == nil)
    }

    /// Depths 65, 450 and 600 as the review asked; 450 and more crashed both sides before.
    @Test(arguments: [65, 450, 600, 100_000])
    func deepEventsAndRequestsAreRefusedWithoutCrashing(depth: Int) throws {
        #expect(throws: ProtocolError.nestedTooDeeply) { try ProtocolCodec.decodeEvent(Self.logLine(arrays: depth)) }
        #expect(throws: ProtocolError.nestedTooDeeply) { try ProtocolCodec.decodeRequest(Self.setPropertiesLine(arrays: depth)) }
        #expect(ProtocolCodec.sequenceNumber(ofUndecodable: Self.setPropertiesLine(arrays: depth)) == nil)
        let objects = String(repeating: #"{"a":"#, count: depth) + "1" + String(repeating: "}", count: depth)
        #expect(JSONValue.parse(objects) == nil)
    }

    @Test func theFoundationConversionStopsAtTheLimitToo() throws {
        var nested: Any = NSNumber(value: 1)
        for _ in 0..<70 { nested = [nested] }
        #expect(JSONValue(foundation: nested) == nil)
        #expect(JSONValue(foundation: nested, maximumDepth: 100) != nil)
    }

    @Test func theValueDepthIsComputedWithoutRecursion() {
        var value = JSONValue.number(1)
        for _ in 0..<600 { value = .array([value]) }
        #expect(value.nestingDepth == 600)
        #expect(HostRequest.setProperties(["a": value]).nestingDepth == 602)
        #expect(HostRequest.pause.nestingDepth == 1)
        #expect(HostRequest.setProperties(["a": [1, ["b": [2]]]]).nestingDepth == 5)
    }
}
