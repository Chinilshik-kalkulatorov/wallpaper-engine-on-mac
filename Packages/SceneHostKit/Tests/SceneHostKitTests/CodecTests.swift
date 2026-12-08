import Foundation
import SceneHostKit
import Testing

@Suite struct JSONValueTests {
    @Test func booleansAndNumbersStayApart() throws {
        let value = try #require(JSONValue.parse(#"{"a":true,"b":1,"c":0,"d":false,"e":1.5,"f":null,"g":"x","h":[1,"2"]}"#))
        #expect(value["a"] == .bool(true))
        #expect(value["b"] == .number(1))
        #expect(value["c"] == .number(0))
        #expect(value["d"] == .bool(false))
        #expect(value["e"] == .number(1.5))
        #expect(value["f"] == .null)
        #expect(value["g"] == .string("x"))
        #expect(value["h"] == .array([.number(1), .string("2")]))
        #expect(value["missing"].isNull)
    }

    @Test func integersAreWrittenWithoutFraction() {
        #expect(JSONValue.number(30).serialized == "30")
        #expect(JSONValue.number(-2).serialized == "-2")
        #expect(JSONValue.number(0.5).serialized == "0.5")
        #expect(JSONValue.number(.nan).serialized == "null")
        #expect(JSONValue.number(.infinity).serialized == "null")
        #expect(JSONValue.number(1e20).serialized == "1e+20")
    }

    @Test func serializedTextIsOneLineAndRoundTrips() throws {
        let nasty = "line one\nline two\r\ttab \"quoted\" back\\slash \u{1}\u{7F} sep\u{2028}para\u{2029} é 日本 🎨"
        let original = JSONValue.object(["text": .string(nasty), "list": [1, 2.25, true, nil], "nested": ["k": "v"]])
        let text = original.serialized
        #expect(!text.contains("\n"))
        #expect(!text.contains("\r"))
        #expect(!text.contains("\u{2028}"))
        #expect(!text.contains("\u{2029}"))
        #expect(text.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F })
        #expect(JSONValue.parse(text) == original)
    }

    @Test func keysAreSorted() {
        #expect(JSONValue.object(["b": 1, "a": 2, "c": 3]).serialized == #"{"a":2,"b":1,"c":3}"#)
    }

    @Test func integerAccessRefusesFractions() {
        #expect(JSONValue.number(3).intValue == 3)
        #expect(JSONValue.number(3.5).intValue == nil)
        #expect(JSONValue.string("3").intValue == nil)
        #expect(JSONValue.number(1e300).intValue == nil)
    }

    @Test func invalidTextIsRejected() {
        #expect(JSONValue.parse("not json") == nil)
        #expect(JSONValue.parse("{\"a\":") == nil)
        #expect(JSONValue.parse("") == nil)
    }
}

@Suite struct RequestCodecTests {
    static let load = LoadParameters(item: "/items/a b", assets: "/assets", width: 2560, height: 1664, fps: 30,
                                     properties: ["tilecolor": "0 0 1", "speed": 1.5, "on": true],
                                     cacheDirectory: "/cache", storageDirectory: "/storage", muted: false)
    static let all: [HostRequest] = [
        .load(load),
        .load(LoadParameters(item: "/i", assets: nil, width: 64, height: 64)),
        .setProperties(["a": "text", "b": 2, "c": false, "d": .null]),
        .pause, .resume,
        .pointer(x: 0.25, y: 0.75, buttons: 5),
        .resize(width: 1280, height: 720, fps: nil),
        .resize(width: 1280, height: 720, fps: 60),
        .unload, .quit,
    ]

    @Test(arguments: Array(all.enumerated()))
    func everyRequestRoundTrips(_ entry: (offset: Int, element: HostRequest)) throws {
        let line = ProtocolCodec.encode(request: entry.element, seq: entry.offset + 7)
        #expect(!line.contains("\n"))
        let decoded = try ProtocolCodec.decodeRequest(line)
        #expect(decoded.seq == entry.offset + 7)
        #expect(decoded.request == entry.element)
    }

    /// The lines of the README, typed out by hand: what a host in another language would receive.
    @Test func linesFromTheSpecificationDecode() throws {
        let load = try ProtocolCodec.decodeRequest(#"{"seq":1,"type":"load","item":"/Users/x/items/123","assets":"/Users/x/assets","width":2560,"height":1664,"fps":30,"properties":{"schemecolor":"0.1 0.2 0.3"},"cacheDir":"/c","storageDir":"/s","muted":true}"#)
        #expect(load.seq == 1)
        guard case .load(let parameters) = load.request else { Issue.record("not a load"); return }
        #expect(parameters.item == "/Users/x/items/123")
        #expect(parameters.assets == "/Users/x/assets")
        #expect(parameters.width == 2560 && parameters.height == 1664 && parameters.fps == 30)
        #expect(parameters.properties == ["schemecolor": "0.1 0.2 0.3"])
        #expect(parameters.cacheDirectory == "/c" && parameters.storageDirectory == "/s" && parameters.muted)

        #expect(try ProtocolCodec.decodeRequest(#"{"seq":2,"type":"setProperties","properties":{"speed":2}}"#).request == .setProperties(["speed": 2]))
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":3,"type":"pause"}"#).request == .pause)
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":4,"type":"resume"}"#).request == .resume)
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":5,"type":"pointer","x":0.5,"y":0.25,"buttons":1}"#).request == .pointer(x: 0.5, y: 0.25, buttons: 1))
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":6,"type":"resize","width":1280,"height":832}"#).request == .resize(width: 1280, height: 832, fps: nil))
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":7,"type":"unload"}"#).request == .unload)
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":8,"type":"quit"}"#).request == .quit)
    }

    @Test func loadDefaults() throws {
        let decoded = try ProtocolCodec.decodeRequest(#"{"seq":1,"type":"load","item":"/i","width":100,"height":50}"#)
        guard case .load(let parameters) = decoded.request else { Issue.record("not a load"); return }
        #expect(parameters.assets == nil)
        #expect(parameters.fps == 30)
        #expect(parameters.properties.isEmpty)
        #expect(parameters.cacheDirectory == nil && parameters.storageDirectory == nil)
        #expect(parameters.muted, "muted is the default")
    }

    @Test func malformedRequestsAreNamed() {
        func error(_ line: String) -> ProtocolError? {
            do { _ = try ProtocolCodec.decodeRequest(line); return nil } catch { return error as? ProtocolError }
        }
        #expect(error("garbage") == .notJSON)
        #expect(error("[1,2]") == .notAnObject)
        #expect(error(#"{"type":"pause"}"#) == .missingField("seq"))
        #expect(error(#"{"seq":"1","type":"pause"}"#) == .badField("seq"))
        #expect(error(#"{"seq":-1,"type":"pause"}"#) == .badField("seq"))
        #expect(error(#"{"seq":1}"#) == .missingField("type"))
        #expect(error(#"{"seq":9,"type":"dance"}"#) == .unknownRequest(type: "dance", seq: 9))
        #expect(error(#"{"seq":1,"type":"load","width":1,"height":1}"#) == .missingField("item"))
        #expect(error(#"{"seq":1,"type":"load","item":"/i","width":1.5,"height":1}"#) == .badField("width"))
        #expect(error(#"{"seq":1,"type":"load","item":"/i","width":1,"height":1,"muted":"no"}"#) == .badField("muted"))
        #expect(error(#"{"seq":1,"type":"load","item":"/i","width":1,"height":1,"properties":[1]}"#) == .badField("properties"))
        #expect(error(#"{"seq":1,"type":"setProperties"}"#) == .missingField("properties"))
        #expect(error(#"{"seq":1,"type":"pointer","x":0.5}"#) == .missingField("y"))
        #expect(error(#"{"seq":1,"type":"resize","width":10}"#) == .missingField("height"))
    }

    @Test func sequenceNumberOfABadRequestIsRecovered() {
        #expect(ProtocolCodec.sequenceNumber(ofUndecodable: #"{"seq":12,"type":"load"}"#) == 12)
        #expect(ProtocolCodec.sequenceNumber(ofUndecodable: "garbage") == nil)
        #expect(ProtocolCodec.sequenceNumber(ofUndecodable: #"{"type":"load"}"#) == nil)
    }

    @Test func aLineOverTheLimitIsRefused() {
        let long = #"{"seq":1,"type":"setProperties","properties":{"a":""# + String(repeating: "x", count: SceneHostProtocolVersion.maximumLineBytes) + #""}}"#
        #expect(throws: ProtocolError.lineTooLong) { try ProtocolCodec.decodeRequest(long) }
    }
}

@Suite struct EventCodecTests {
    static let loaded = LoadedEvent(
        seq: 4, ok: true, error: nil, diagnostics: ["note one", "note \"two\""], unresolved: ["materials/x.tex"],
        issues: [LoadIssue(kind: "shader", object: 20, message: "shader x failed"), LoadIssue(kind: "sound", message: "no file")],
        properties: [
            DeclaredProperty(name: "schemecolor", type: "color", label: "Scheme colour", value: "0.1 0.2 0.3"),
            DeclaredProperty(name: "speed", type: "slider", label: "Speed", value: 1.5, minimum: 0, maximum: 10, step: 0.1),
            DeclaredProperty(name: "mode", type: "combo", label: "Mode", value: "2",
                             options: [.init(label: "One", value: "1"), .init(label: "Two", value: "2")]),
            DeclaredProperty(name: "on", type: "bool", label: "On", value: true),
        ],
        sceneWidth: 3840, sceneHeight: 2160, drawableObjects: 12, layersBuilt: 11)

    static let all: [HostEvent] = [
        .hello(HelloEvent(engine: "mirage", engineVersion: "a0c3335+driftglass.1", pid: 4242, maximumWidth: 2560,
                          maximumHeight: 1664, transport: .machRendezvous)),
        .hello(HelloEvent(engine: "x", engineVersion: "1", pid: 1, maximumWidth: 1, maximumHeight: 1, transport: .globalID)),
        .reply(ReplyEvent(seq: 3, ok: true)),
        .reply(ReplyEvent(seq: 3, ok: false, error: "no scene is loaded")),
        .loaded(loaded),
        .loaded(LoadedEvent(seq: 1, ok: false, error: "item folder not found: /x")),
        .surfaces(SurfacesEvent(generation: 2, count: 3, width: 2560, height: 1664, transport: .machRendezvous)),
        .surfaces(SurfacesEvent(generation: 1, count: 3, width: 64, height: 48, transport: .globalID, ids: [11, 12, 4_000_000_000])),
        .frame(FrameEvent(generation: 2, surface: 1, frame: 1234, time: 41.125, renderMilliseconds: 3.5, gpuMilliseconds: 0.875)),
        .stats(StatsEvent(footprint: 123_456_789, fps: 29.97, frames: 900, skipped: 2, paused: false, loaded: true, time: 30.5)),
        .stats(StatsEvent(footprint: 5_000_000, fps: 0, frames: 0, skipped: 0, paused: true, loaded: true, time: 0)),
        .log(level: .warning, text: "something\nwith a line break"),
        .error(text: "frame failed", fatal: false),
        .error(text: "out of memory", fatal: true),
    ]

    @Test(arguments: Array(all.enumerated()))
    func everyEventRoundTrips(_ entry: (offset: Int, element: HostEvent)) throws {
        let line = ProtocolCodec.encode(event: entry.element)
        #expect(!line.contains("\n"))
        #expect(try ProtocolCodec.decodeEvent(line) == entry.element)
    }

    @Test func linesFromTheSpecificationDecode() throws {
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"hello","protocol":1,"engine":"mirage","engineVersion":"a0c3335+driftglass.1","pid":4242,"maxWidth":2560,"maxHeight":1664,"transport":"mach-rendezvous"}"#)
            == .hello(HelloEvent(engine: "mirage", engineVersion: "a0c3335+driftglass.1", pid: 4242, maximumWidth: 2560, maximumHeight: 1664, transport: .machRendezvous)))
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"reply","seq":3,"ok":false,"error":"no scene is loaded"}"#)
            == .reply(ReplyEvent(seq: 3, ok: false, error: "no scene is loaded")))
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"surfaces","generation":1,"count":3,"width":2560,"height":1664,"pixelFormat":"BGRA","colorSpace":"sRGB","transport":"mach-rendezvous"}"#)
            == .surfaces(SurfacesEvent(generation: 1, count: 3, width: 2560, height: 1664, transport: .machRendezvous)))
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"frame","generation":1,"surface":2,"frame":17,"time":0.566667,"renderMs":1.25,"gpuMs":0.31}"#)
            == .frame(FrameEvent(generation: 1, surface: 2, frame: 17, time: 0.566667, renderMilliseconds: 1.25, gpuMilliseconds: 0.31)))
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"stats","footprint":104857600,"fps":30,"frames":60,"skipped":0,"paused":false,"loaded":true,"time":2}"#)
            == .stats(StatsEvent(footprint: 104_857_600, fps: 30, frames: 60, skipped: 0, paused: false, loaded: true, time: 2)))
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"log","level":"info","text":"hello"}"#) == .log(level: .info, text: "hello"))
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"error","text":"boom","fatal":true}"#) == .error(text: "boom", fatal: true))
        let loaded = try ProtocolCodec.decodeEvent(#"{"type":"loaded","seq":1,"ok":true,"diagnostics":[],"unresolved":["models/util/solidlayer.json"],"issues":[{"kind":"model","object":1,"message":"model not found: models/util/solidlayer.json"}],"properties":[{"name":"tilecolor","type":"color","label":"Tile colour","value":"1 0.5 0"}],"scene":{"width":1280,"height":720,"drawableObjects":3,"layersBuilt":2}}"#)
        guard case .loaded(let event) = loaded else { Issue.record("not loaded"); return }
        #expect(event.ok && event.seq == 1)
        #expect(event.unresolved == ["models/util/solidlayer.json"])
        #expect(event.issues == [LoadIssue(kind: "model", object: 1, message: "model not found: models/util/solidlayer.json")])
        #expect(event.properties.first?.value == "1 0.5 0")
        #expect(event.sceneWidth == 1280 && event.sceneHeight == 720 && event.drawableObjects == 3 && event.layersBuilt == 2)
    }

    @Test func anUnknownEventTypeIsNotAnError() throws {
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"telemetry","x":1}"#) == .unknown(type: "telemetry"))
    }

    @Test func unknownFieldsAreIgnored() throws {
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"reply","seq":1,"ok":true,"future":"field"}"#) == .reply(ReplyEvent(seq: 1, ok: true)))
    }

    @Test func malformedEventsAreNamed() {
        func error(_ line: String) -> ProtocolError? {
            do { _ = try ProtocolCodec.decodeEvent(line); return nil } catch { return error as? ProtocolError }
        }
        #expect(error("\u{1}\u{2} not json at all }}}") == .notJSON)
        #expect(error("42") == .notAnObject)
        #expect(error(#"{"seq":1}"#) == .missingField("type"))
        #expect(error(#"{"type":"reply","ok":true}"#) == .missingField("seq"))
        #expect(error(#"{"type":"frame","generation":1,"surface":"0","frame":1,"time":0}"#) == .badField("surface"))
        #expect(error(#"{"type":"surfaces","generation":1,"count":3,"width":1,"height":1,"pixelFormat":"RGBA","transport":"mach-rendezvous"}"#) == .badField("pixelFormat"))
        #expect(error(#"{"type":"surfaces","generation":1,"count":3,"width":1,"height":1,"pixelFormat":"BGRA","transport":"carrier-pigeon"}"#) == .badField("transport"))
        #expect(error(#"{"type":"surfaces","generation":1,"count":3,"width":1,"height":1,"pixelFormat":"BGRA","transport":"global-id","ids":[1,2]}"#) == .badField("ids"))
        #expect(error(#"{"type":"hello","protocol":1,"engine":"x","engineVersion":"1","pid":1,"maxWidth":1,"maxHeight":1,"transport":"nope"}"#) == .badField("transport"))
    }
}

@Suite struct LineFramerTests {
    @Test func linesSplitAcrossChunks() {
        var framer = LineFramer()
        #expect(framer.append(Data("{\"a\":".utf8)).isEmpty)
        #expect(framer.pendingByteCount == 5)
        #expect(framer.append(Data("1}\n{\"b\":2}\n{\"c\"".utf8)) == [.line("{\"a\":1}"), .line("{\"b\":2}")])
        #expect(framer.append(Data(":3}\n".utf8)) == [.line("{\"c\":3}")])
        #expect(framer.pendingByteCount == 0)
    }

    @Test func emptyLinesAndCarriageReturns() {
        var framer = LineFramer()
        #expect(framer.append(Data("\n\r\nabc\r\n\n".utf8)) == [.line("abc")])
    }

    @Test func aLineOverTheLimitIsReportedOnceAndSkipped() {
        var framer = LineFramer(limit: 10)
        #expect(framer.append(Data("0123456789AB".utf8)) == [.tooLong])
        #expect(framer.append(Data("still the same line".utf8)).isEmpty)
        #expect(framer.append(Data(" end\nok\n".utf8)) == [.line("ok")])
        #expect(framer.append(Data("0123456789ABC\nfine\n".utf8)) == [.tooLong, .line("fine")])
    }

    @Test func bytesThatAreNotTextAreReported() {
        var framer = LineFramer()
        #expect(framer.append(Data([0xFF, 0xFE, 0x0A, 0x61, 0x0A])) == [.notText, .line("a")])
    }

    @Test func multiByteCharactersSplitAcrossChunks() {
        var framer = LineFramer()
        let bytes = Array("é日🎨\n".utf8)
        var outputs: [LineFramer.Output] = []
        for byte in bytes { outputs += framer.append(Data([byte])) }
        #expect(outputs == [.line("é日🎨")])
    }
}
