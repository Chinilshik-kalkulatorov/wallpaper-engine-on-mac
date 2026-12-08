import Foundation
import Testing
@testable import AgentCore

@Suite("Request parsing")
struct RequestParsingTests {
    private func parsed(_ line: String) -> ControlRequest? {
        try? ControlRequest.parse(line: line).get()
    }

    private func error(_ line: String) -> String? {
        if case .failure(let error) = ControlRequest.parse(line: line) { return error.message }
        return nil
    }

    @Test func setWithPathOnlyIsMutedOnAllDisplays() {
        #expect(parsed(#"{"request":"set","path":"/clips/a.mp4"}"#) == .set(path: "/clips/a.mp4", display: nil, muted: true))
    }

    @Test func setWithDisplayAndSound() {
        #expect(parsed(#"{"request":"set","path":"/clips/a.mp4","display":3,"muted":false}"#)
            == .set(path: "/clips/a.mp4", display: 3, muted: false))
    }

    @Test func simpleRequests() {
        #expect(parsed(#"{"request":"pause"}"#) == .pause(display: nil))
        #expect(parsed(#"{"request":"resume","display":1}"#) == .resume(display: 1))
        #expect(parsed(#"{"request":"stop"}"#) == .stop(display: nil))
        #expect(parsed(#"{"request":"status"}"#) == .status)
    }

    @Test func surroundingWhitespaceAndUnknownFieldsAreAccepted() {
        #expect(parsed("  {\"request\":\"status\",\"future\":{\"x\":1}}\r\n") == .status)
    }

    @Test func nullDisplayMeansAllDisplays() {
        #expect(parsed(#"{"request":"pause","display":null}"#) == .pause(display: nil))
    }

    @Test func pathsWithSpacesAndUnicodeSurvive() {
        let path = "/Users/someone/Library/Application Support/Обои/ролик 1.mp4"
        let line = ControlRequest.set(path: path, display: nil, muted: true).encodedLine()
        #expect(parsed(line) == .set(path: path, display: nil, muted: true))
        #expect(!line.contains("\n"))
    }

    @Test(arguments: [
        ControlRequest.set(path: "/a/b.webm", display: 7, muted: false),
        .set(path: "/a/b.webm", display: nil, muted: true),
        .pause(display: 2), .resume(display: nil), .stop(display: 4294967295), .status,
    ])
    func encodingRoundTrips(request: ControlRequest) {
        #expect(parsed(request.encodedLine()) == request)
    }

    @Test func malformedLinesAreRejectedWithAReason() {
        #expect(error("") == "empty request")
        #expect(error("   ") == "empty request")
        #expect(error("status") == "request is not valid JSON")
        #expect(error("[1,2]") == "request must be a JSON object")
        #expect(error("{}") == "missing field \"request\"")
        #expect(error(#"{"request":5}"#) == "field \"request\" must be a string")
        #expect(error(#"{"request":"reboot"}"#)?.hasPrefix("unknown request \"reboot\"") == true)
    }

    @Test func setNeedsAnAbsolutePath() {
        #expect(error(#"{"request":"set"}"#) == "\"set\" needs a \"path\"")
        #expect(error(#"{"request":"set","path":""}"#) == "field \"path\" must be a non-empty string")
        #expect(error(#"{"request":"set","path":7}"#) == "field \"path\" must be a non-empty string")
        #expect(error(#"{"request":"set","path":"clips/a.mp4"}"#) == "field \"path\" must be an absolute path")
        #expect(error(#"{"request":"set","path":"~/a.mp4"}"#) == "field \"path\" must be an absolute path")
    }

    @Test func displayMustBeANonNegativeInteger() {
        let expected = "field \"display\" must be a non-negative integer"
        #expect(error(#"{"request":"pause","display":-1}"#) == expected)
        #expect(error(#"{"request":"pause","display":1.5}"#) == expected)
        #expect(error(#"{"request":"pause","display":"1"}"#) == expected)
        #expect(error(#"{"request":"pause","display":true}"#) == expected)
        #expect(error(#"{"request":"pause","display":4294967296}"#) == expected)
    }

    @Test func mutedMustBeABoolean() {
        #expect(error(#"{"request":"set","path":"/a","muted":1}"#) == "field \"muted\" must be true or false")
        #expect(error(#"{"request":"set","path":"/a","muted":"no"}"#) == "field \"muted\" must be true or false")
    }

    @Test func overlongLineIsRejected() {
        let line = #"{"request":"set","path":"/"# + String(repeating: "a", count: ControlRequest.maxLineBytes) + #""}"#
        #expect(error(line)?.contains("longer than") == true)
    }
}

@Suite("Reply encoding")
struct ReplyTests {
    private func sampleState() -> AgentState {
        let wallpaper = WallpaperState(source: "/items/1", kind: "video", title: "Rain", media: "/items/1/rain.webm",
                                       playbackFile: "/cache/abc-rain.mp4", remuxed: true, muted: true, codec: "vp09",
                                       videoWidth: 2560, videoHeight: 1664, frameRate: 30, duration: 8, position: 1.5, loopCount: 2)
        let display = DisplayState(id: 1, uuid: "37D8832A-2D66-02CA-B9F7-8F30A301B230", name: "Built-in", pointWidth: 1470,
                                   pointHeight: 956, layerScale: 1.741, layerPixelWidth: 2560, layerPixelHeight: 1664,
                                   windowNumber: 99, windowVisible: true, wallpaper: wallpaper, playing: false,
                                   pauseReasons: ["occluded", "locked"], error: nil)
        return AgentState(pid: 42, level: "desktop", levelValue: -2147483623, displays: [display],
                          process: ProcessStats(footprintBytes: 50_000_000, cpuSeconds: 1.25, uptimeSeconds: 60))
    }

    @Test func replyIsOneLineAndRoundTrips() throws {
        let reply = ControlReply(ok: false, error: "no such file or folder: /x\ny", state: sampleState())
        let line = reply.encodedLine()
        #expect(!line.contains("\n"))
        #expect(try ControlReply.decode(line: line) == reply)
    }

    @Test func successfulReplyHasNoErrorField() throws {
        let line = ControlReply(ok: true, error: nil, state: sampleState()).encodedLine()
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(object["ok"] as? Bool == true)
        #expect(object["error"] == nil)
        #expect(object["state"] is [String: Any])
    }
}

@Suite("Process statistics")
struct ProcessStatsTests {
    @Test func reportsThisProcess() {
        let stats = ProcessStats.current()
        #expect(stats.footprintBytes > 1_000_000)
        #expect(stats.cpuSeconds > 0)
    }
}

@Suite("Requests with user properties")
struct PropertyRequestTests {
    private func parsed(_ line: String) -> ControlRequest? {
        try? ControlRequest.parse(line: line).get()
    }

    private func error(_ line: String) -> String? {
        if case .failure(let error) = ControlRequest.parse(line: line) { return error.message }
        return nil
    }

    @Test func setTakesPropertiesAndTheNetworkSwitch() {
        #expect(parsed(#"{"request":"set","path":"/items/1","properties":{"speed":2.5,"glow":false,"tint":"1 0 0","count":3},"allowNetwork":true}"#)
            == .set(path: "/items/1", display: nil, muted: true,
                    properties: ["speed": .number(2.5), "glow": .bool(false), "tint": .string("1 0 0"), "count": .number(3)],
                    allowNetwork: true))
        // Both are optional, and null means "not given".
        #expect(parsed(#"{"request":"set","path":"/items/1","properties":null,"allowNetwork":null}"#)
            == .set(path: "/items/1", display: nil, muted: true))
        #expect(parsed(#"{"request":"set","path":"/items/1","properties":{}}"#) == .set(path: "/items/1", display: nil, muted: true))
    }

    @Test func setProperties() {
        #expect(parsed(#"{"request":"set-properties","properties":{"speed":4}}"#)
            == .setProperties(properties: ["speed": .number(4)], display: nil))
        #expect(parsed(#"{"request":"set-properties","properties":{"glow":true},"display":2}"#)
            == .setProperties(properties: ["glow": .bool(true)], display: 2))
        #expect(ControlRequest.setProperties(properties: [:], display: nil).name == "set-properties")
    }

    @Test func aBooleanIsNotANumber() {
        // true must stay true and 1 must stay 1: a checkbox refuses the one, a slider the other.
        #expect(parsed(#"{"request":"set-properties","properties":{"a":true,"b":1,"c":0,"d":false}}"#)
            == .setProperties(properties: ["a": .bool(true), "b": .number(1), "c": .number(0), "d": .bool(false)], display: nil))
    }

    @Test(arguments: [
        ControlRequest.set(path: "/a", display: 3, muted: false, properties: ["speed": .number(2.5), "n": .number(-7)], allowNetwork: true),
        .set(path: "/a", display: nil, muted: true, properties: ["text": .string("a \"b\"\n\u{2028}c"), "on": .bool(true)], allowNetwork: false),
        .setProperties(properties: ["tint": .string("0.5 0.25 1"), "big": .number(1e12), "small": .number(0.001)], display: nil),
        .setProperties(properties: ["glow": .bool(false)], display: 9),
    ])
    func encodingRoundTrips(request: ControlRequest) {
        let line = request.encodedLine()
        #expect(!line.contains("\n"))
        #expect(parsed(line) == request)
    }

    @Test func aSetWithoutExtrasIsTheLineAnOlderAgentKnows() throws {
        let line = ControlRequest.set(path: "/a.mp4", display: nil, muted: true).encodedLine()
        #expect(line == #"{"muted":true,"path":"/a.mp4","request":"set"}"#)
    }

    @Test func malformedPropertiesAreRejectedWithAReason() {
        #expect(error(#"{"request":"set","path":"/a","properties":[1]}"#) == "field \"properties\" must be an object of name and value pairs")
        #expect(error(#"{"request":"set","path":"/a","properties":"speed=1"}"#) == "field \"properties\" must be an object of name and value pairs")
        #expect(error(#"{"request":"set","path":"/a","properties":{"speed":null}}"#) == "the value of property \"speed\" must be true, false, a number or a string")
        #expect(error(#"{"request":"set","path":"/a","properties":{"speed":[1]}}"#) == "the value of property \"speed\" must be true, false, a number or a string")
        #expect(error(#"{"request":"set","path":"/a","properties":{"speed":{"value":1}}}"#) == "the value of property \"speed\" must be true, false, a number or a string")
        #expect(error(#"{"request":"set","path":"/a","properties":{"":1}}"#) == "a property name is empty")
        #expect(error(#"{"request":"set","path":"/a","allowNetwork":"yes"}"#) == "field \"allowNetwork\" must be true or false")
        #expect(error(#"{"request":"set","path":"/a","allowNetwork":1}"#) == "field \"allowNetwork\" must be true or false")
        #expect(error(#"{"request":"set-properties"}"#) == "\"set-properties\" needs \"properties\"")
        #expect(error(#"{"request":"set-properties","properties":{}}"#) == "\"properties\" names no property")
        #expect(error(#"{"request":"set-properties","properties":{"a":1},"display":-1}"#) == "field \"display\" must be a non-negative integer")
    }

    @Test func tooManyPropertiesAreRejected() {
        let pairs = (0...ControlRequest.maxProperties).map { "\"p\($0)\":1" }.joined(separator: ",")
        #expect(error("{\"request\":\"set-properties\",\"properties\":{\(pairs)}}")?.contains("more than") == true)
    }
}

@Suite("Reply with a web wallpaper")
struct WebReplyTests {
    private func webWallpaper() -> WallpaperState {
        let web = WebStatus(origin: "dgitem://item-0123456789abcdef0123", entry: "index.html", itemKey: "3141592653",
                            dataStore: "0B0C7A52-6F0B-5D3C-9B60-1C5B1D4C2E11", loaded: true, visibility: "hidden",
                            announcedFrameRate: 30, paused: true, pointerEvents: 12,
                            network: WebStatus.Network(allowed: false, blockedRequests: 5,
                                                       blockedHosts: [WebStatus.HostCount(host: "example.com", count: 4), WebStatus.HostCount(host: "cdn.example.net", count: 1)],
                                                       refusedNavigations: 1, refusedHosts: [WebStatus.HostCount(host: "example.com", count: 1)]),
                            api: WebStatus.API(applyUserProperties: true, applyGeneralProperties: true, setPaused: false,
                                               propertiesDelivered: true, userPropertyCalls: 2,
                                               requestedUnsupported: ["wallpaperRegisterAudioListener"]))
        let renderer = RendererStatus(kind: "web", health: "ok", failure: nil, notes: [],
                                      processes: [RendererProcess(role: "web-content", pid: 500, footprintBytes: 90_000_000, cpuSeconds: 1.5,
                                                                  ageSeconds: 20, attribution: "launch-services-name")],
                                      web: web)
        let properties = [
            PropertyState(name: "speed", type: "slider", label: "Speed", settable: true, value: .number(4), defaultValue: .number(2),
                          source: "override", min: 0, max: 10, step: nil, options: nil),
            PropertyState(name: "shape", type: "combo", label: "Shape", settable: true, value: .string("square"), defaultValue: .string("circle"),
                          source: "preset", options: [PropertyState.Option(label: "Circle", value: .string("circle")),
                                                      PropertyState.Option(label: "Square", value: .string("square"))]),
            PropertyState(name: "heading", type: "group", label: "Display", settable: false, value: nil, defaultValue: nil, source: "default"),
        ]
        return WallpaperState(source: "/items/2002", kind: "web", title: "Clock", media: "/items/1001/index.html",
                              playbackFile: "/items/1001/index.html", remuxed: false, muted: true, codec: "", videoWidth: 0,
                              videoHeight: 0, frameRate: 0, duration: 0, position: 12.5, loopCount: 0,
                              preview: "/items/1001/preview.jpg", preset: PresetState(dependency: "1001", base: "/items/1001"),
                              allowNetwork: false, properties: properties, issues: ["preset: something was skipped"], renderer: renderer)
    }

    private func state(_ wallpaper: WallpaperState) -> AgentState {
        let display = DisplayState(id: 1, uuid: "U", name: "Built-in", pointWidth: 1470, pointHeight: 956, layerScale: 1.741,
                                   layerPixelWidth: 2560, layerPixelHeight: 1664, windowNumber: 99, windowVisible: true,
                                   wallpaper: wallpaper, playing: false, pauseReasons: ["occluded"], error: nil)
        return AgentState(pid: 42, level: "desktop", levelValue: -2147483623, displays: [display],
                          process: ProcessStats(footprintBytes: 50_000_000, cpuSeconds: 1.25, uptimeSeconds: 60))
    }

    @Test func roundTrips() throws {
        let reply = ControlReply(ok: true, error: nil, state: state(webWallpaper()))
        let line = reply.encodedLine()
        #expect(!line.contains("\n"))
        #expect(try ControlReply.decode(line: line) == reply)
        #expect(reply.state.version == 2)
    }

    @Test func propertyValuesAreBareScalarsOnTheWire() throws {
        let line = ControlReply(ok: true, error: nil, state: state(webWallpaper())).encodedLine()
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let displays = try #require((object["state"] as? [String: Any])?["displays"] as? [[String: Any]])
        let wallpaper = try #require(displays.first?["wallpaper"] as? [String: Any])
        let properties = try #require(wallpaper["properties"] as? [[String: Any]])
        #expect(properties[0]["value"] as? Int == 4)
        #expect(properties[0]["defaultValue"] as? Int == 2)
        #expect(properties[0]["max"] as? Int == 10)
        #expect(properties[1]["value"] as? String == "square")
        #expect((properties[1]["options"] as? [[String: Any]])?.count == 2)
        #expect(properties[2]["value"] == nil)
        #expect(wallpaper["allowNetwork"] as? Bool == false)
        let web = try #require((wallpaper["renderer"] as? [String: Any])?["web"] as? [String: Any])
        #expect((web["network"] as? [String: Any])?["blockedRequests"] as? Int == 5)
        #expect(((web["api"] as? [String: Any])?["requestedUnsupported"] as? [String]) == ["wallpaperRegisterAudioListener"])
    }

    @Test func aVersionOneClientStillFindsEveryFieldItKnows() throws {
        // Every key of the version 1 wallpaper is present for a web wallpaper too.
        let line = ControlReply(ok: true, error: nil, state: state(webWallpaper())).encodedLine()
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let displays = try #require((object["state"] as? [String: Any])?["displays"] as? [[String: Any]])
        let wallpaper = try #require(displays.first?["wallpaper"] as? [String: Any])
        for key in ["source", "kind", "title", "media", "playbackFile", "remuxed", "muted", "codec", "videoWidth", "videoHeight",
                    "frameRate", "duration", "position", "loopCount"] {
            #expect(wallpaper[key] != nil, "\(key) is missing")
        }
    }

    @Test func aVersionOneReplyStillDecodes() throws {
        // A reply as the agent of increment 1 wrote it: none of the new keys.
        let line = #"{"ok":true,"state":{"version":1,"pid":123,"level":"desktop","levelValue":-2147483623,"process":{"footprintBytes":16000000,"cpuSeconds":1.3,"uptimeSeconds":70},"displays":[{"id":1,"uuid":"U","name":"Built-in Retina Display","pointWidth":1470,"pointHeight":956,"layerScale":1.7406,"layerPixelWidth":2559,"layerPixelHeight":1664,"windowNumber":13284,"windowVisible":true,"playing":true,"pauseReasons":[],"wallpaper":{"source":"/a.mp4","kind":"video","title":"a","media":"/a.mp4","playbackFile":"/a.mp4","remuxed":false,"muted":true,"codec":"avc1","videoWidth":2560,"videoHeight":1664,"frameRate":30,"duration":10,"position":3.2,"loopCount":4}}]}}"#
        let reply = try ControlReply.decode(line: line)
        let wallpaper = try #require(reply.state.displays.first?.wallpaper)
        #expect(wallpaper.codec == "avc1")
        #expect(wallpaper.properties == nil)
        #expect(wallpaper.renderer == nil)
        #expect(wallpaper.allowNetwork == nil)
    }
}
