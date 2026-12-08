import Foundation
import Testing
@testable import AgentCore

/// What the review of round 2 of 1.0.0 found in the parts that need no agent
/// (docs/02-architecture.md, "Increment 11 contract", round 2):
///
/// - a number far out of range in `weekStart` or in the option `fps` ended the process (the
///   conversion to a whole number trapped before the range was looked at), and the catalogue
///   file reaches the same parsers at every state read;
/// - a day-time playlist changed an hour off the wall clock on a day when the clock is set
///   forward or back;
/// - the catalogue file was refused above 4 MiB, less than what the menu may show, and was
///   read by its name after it had been checked by its name;
/// - the help of `driftglassctl` did not name the options of round 2.
@Suite("Round 2 review: numbers, the clock, the catalogue file")
struct RoundTwoReviewTests {
    static func items(_ count: Int) -> [PlaylistItem] {
        (0..<count).map { PlaylistItem(key: "k\($0)", path: "/w/\($0)") }
    }

    // MARK: Numbers far out of range

    @Test func aNumberFarOutOfRangeIsRefusedAndEndsNothing() throws {
        func playlist(_ extra: String) -> Any {
            try! JSONSerialization.jsonObject(with: Data(#"{"name":"x","mode":"weekday","items":[{"key":"a","path":"/a"}]\#(extra)}"#.utf8))
        }
        for value in ["1e300", "-1e300", "9223372036854775808", "1e19", "7", "-1", "2.5", "true", "\"3\""] {
            guard case .failure(let failure) = PlaylistSpec.parse(playlist(",\"weekStart\":\(value)")) else {
                Issue.record("weekStart \(value) was taken")
                continue
            }
            #expect(failure.code == .invalidProperty && failure.message.contains("weekStart"), "\(value): \(failure.message)")
        }
        for value in ["0", "6", "3.0"] {
            guard case .success(let spec) = PlaylistSpec.parse(playlist(",\"weekStart\":\(value)")) else {
                Issue.record("weekStart \(value) was refused")
                continue
            }
            #expect(spec.weekStart == Int(Double(value)!))
        }
        func options(_ text: String) -> Result<OptionChanges, Failure> {
            OptionChanges.parse(try! JSONSerialization.jsonObject(with: Data(text.utf8)))
        }
        for value in ["1e300", "-1e300", "9223372036854775808", "1e19", "9", "121", "30.5", "true"] {
            guard case .failure(let failure) = options("{\"fps\":\(value)}") else {
                Issue.record("fps \(value) was taken")
                continue
            }
            #expect(failure.code == .invalidProperty && failure.message.contains("fps"), "\(value): \(failure.message)")
        }
        #expect(try options(#"{"fps":60}"#).get().fps == 60 && options(#"{"fps":10.0}"#).get().fps == 10)
        // The whole request line, as the agent's socket reads it.
        let line = #"{"request":"set-playlist","playlist":{"name":"x","mode":"weekday","weekStart":1e300,"items":[{"key":"a","path":"/a"}]}}"#
        if case .success = ControlRequest.parse(line: line) { Issue.record("the request with weekStart 1e300 was taken") }
        if case .success = ControlRequest.parse(line: #"{"request":"set-options","options":{"fps":1e300}}"#) {
            Issue.record("the request with fps 1e300 was taken")
        }
    }

    @Test func theCatalogueFileWithSuchNumbersLeavesTheEntryOutAndKeepsTheOthers() throws {
        // The file the window application writes reaches the same parsers at every state read
        // and menu opening: an entry that cannot be used is left out, with a note.
        let text = #"""
        {"playlists":[
           {"name":"Bad","playlist":{"name":"Bad","mode":"weekday","weekStart":1e300,"items":[{"key":"a","path":"/a"}]}},
           {"name":"Good","playlist":{"name":"Good","mode":"weekday","weekStart":6,"items":[{"key":"a","path":"/a"}]}}],
         "recent":[
           {"title":"Bad","kind":"wallpaper","payload":{"path":"/w/bad","options":{"fps":1e300}}},
           {"title":"Bad list","kind":"playlist","payload":{"name":"B","weekStart":-1e300,"items":[{"key":"a","path":"/a","options":{"fps":1e19}}]}},
           {"title":"Good","kind":"wallpaper","payload":{"path":"/w/good","options":{"fps":24}}}]}
        """#
        let catalogue = try AgentCatalogue.parse(Data(text.utf8))
        #expect(catalogue.playlists.map(\.title) == ["Good"] && catalogue.recent.map(\.title) == ["Good"])
        #expect(catalogue.skipped.count == 3, "\(catalogue.skipped)")
        #expect(catalogue.skipped.contains { $0.hasPrefix("playlists[0]") && $0.contains("weekStart") })
        #expect(catalogue.skipped.contains { $0.hasPrefix("recent[0]") && $0.contains("fps") })
        // And through the reader, which is what the agent calls.
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent(AgentCatalogue.fileName)
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let reader = CatalogueReader(directory: scratch.url)
        #expect(reader.refresh().recent.count == 1 && reader.state.file == "ok" && reader.state.skipped?.count == 3)
    }

    // MARK: The clock on a day when it is set forward or back

    static func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0, in zone: TimeZone,
                       second occurrence: Bool = false) throws -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        let first = try #require(calendar.date(from: parts))
        // A time the clock shows twice (it is set back): the calendar gives the first; the
        // second is an hour later.
        return first.timeIntervalSince1970 + (occurrence ? 3600 : 0)
    }

    func near(_ value: Double?, _ expected: Double, within tolerance: Double = 0.01) -> Bool {
        guard let value else { return false }
        return abs(value - expected) <= tolerance
    }

    @Test func aDayTimeMarkerIsATimeOnTheWallClockAlsoWhenTheClockIsSet() throws {
        var items = Self.items(2)
        items[0].dayEnd = 0.5   // "12:00"
        let noon = PlaylistSpec(name: "Day", items: items, mode: .daytime)
        // (zone, the day the clock is set forward, the day it is set back, the hours of the day)
        let days: [(String, (Int, Int, Int), Double)] = [
            ("Europe/Berlin", (2026, 3, 29), 23), ("Europe/Berlin", (2026, 10, 25), 25),
            ("America/New_York", (2026, 3, 8), 23), ("America/New_York", (2026, 11, 1), 25),
            ("Europe/Berlin", (2026, 6, 10), 24), ("Asia/Tashkent", (2026, 3, 29), 24),
        ]
        for (name, (year, month, day), hours) in days {
            let zone = try #require(TimeZone(identifier: name))
            func at(_ hour: Int, _ minute: Int, _ second: Int = 0) throws -> Double {
                try Self.moment(year, month, day, hour, minute, second, in: zone)
            }
            let label = "\(name) \(year)-\(month)-\(day)"
            #expect(noon.scheduledIndex(wall: try at(11, 59, 59), in: zone) == 0, "\(label): 11:59:59 is before noon")
            #expect(noon.scheduledIndex(wall: try at(12, 0, 0), in: zone) == 1, "\(label): the change comes at 12:00:00")
            #expect(noon.scheduledIndex(wall: try at(12, 59, 59), in: zone) == 1, "\(label)")
            #expect(near(PlaylistSpec.dayFraction(wall: try at(12, 0), in: zone), 0.5, within: 0.000_001), "\(label)")
            // From 00:30 the way to noon is as long as the day's morning really is.
            let morning = (hours - 24) + 11.5
            #expect(near(noon.secondsUntilScheduledChange(wall: try at(0, 30), in: zone), morning * 3600), "\(label): \(morning) h to noon")
            // And from noon, midnight is 12 hours away on every one of these days.
            #expect(near(noon.secondsUntilScheduledChange(wall: try at(12, 0), in: zone), 12 * 3600), "\(label)")
            // The moment the wait names is the moment of the change.
            let start = try at(0, 30)
            let wait = try #require(noon.secondsUntilScheduledChange(wall: start, in: zone))
            #expect(noon.scheduledIndex(wall: start + wait - 1, in: zone) == 0 && noon.scheduledIndex(wall: start + wait, in: zone) == 1, "\(label)")
        }
    }

    @Test func aMarkerInsideTheHourThatIsSkippedOrRepeatedFollowsTheClock() throws {
        let berlin = try #require(TimeZone(identifier: "Europe/Berlin"))
        let spec = try #require(try? PlaylistSpec.parse([
            "name": "Night", "mode": "daytime",
            "items": [["key": "a", "path": "/a", "dayEnd": "02:30"], ["key": "b", "path": "/b"]] as [[String: Any]],
        ] as [String: Any]).get())
        // 29 March 2026: the clock goes from 01:59:59 to 03:00:00. 02:30 is never shown; the
        // change comes when the clock jumps over it.
        let before = try Self.moment(2026, 3, 29, 1, 0, in: berlin)
        #expect(spec.scheduledIndex(wall: before, in: berlin) == 0)
        #expect(near(spec.secondsUntilScheduledChange(wall: before, in: berlin), 3600), "one hour to the jump")
        #expect(spec.scheduledIndex(wall: before + 3599, in: berlin) == 0 && spec.scheduledIndex(wall: before + 3600, in: berlin) == 1)
        // 25 October 2026: 02:00 to 03:00 is shown twice. The first 02:30 changes to the second
        // item, the clock going back to 02:00 names the first again, the second 02:30 changes again.
        let early = try Self.moment(2026, 10, 25, 2, 15, in: berlin)
        #expect(spec.scheduledIndex(wall: early, in: berlin) == 0)
        #expect(near(spec.secondsUntilScheduledChange(wall: early, in: berlin), 900))
        let firstPass = early + 1800   // the first 02:45
        #expect(spec.scheduledIndex(wall: firstPass, in: berlin) == 1)
        #expect(near(spec.secondsUntilScheduledChange(wall: firstPass, in: berlin), 900), "the clock is set back in 15 minutes, and names the first item again")
        let back = firstPass + 900     // 02:00 for the second time
        #expect(spec.scheduledIndex(wall: back, in: berlin) == 0)
        #expect(near(spec.secondsUntilScheduledChange(wall: back, in: berlin), 1800), "half an hour to the second 02:30")
        #expect(spec.scheduledIndex(wall: back + 1800, in: berlin) == 1)
        #expect(near(spec.secondsUntilScheduledChange(wall: back + 1800, in: berlin), 21.5 * 3600), "then midnight")
        // A runner on that night is due at each of the three moments and at none between.
        var runner = PlaylistRunner(spec: spec, at: PlaylistClockReading(wall: early, monotonic: 0), seed: 1, timeZone: berlin)
        runner.shown()
        var changes: [Double] = []
        var offset = 0.0
        while offset <= 4 * 3600 {
            let reading = PlaylistClockReading(wall: early + offset, monotonic: offset)
            if runner.isDue(at: reading, timeZone: berlin) {
                changes.append(offset)
                runner.followClock(at: reading, timeZone: berlin)
                runner.shown()
            }
            offset += 60
        }
        #expect(changes == [900, 2700, 4500], "\(changes)")
    }

    // MARK: The catalogue file

    @Test func theCatalogueFileHoldsWhatTheMenuMayShow() throws {
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent(AgentCatalogue.fileName)
        var lines: [String] = []
        let reader = CatalogueReader(directory: scratch.url) { lines.append($0) }
        // Five saved playlists of a thousand items with a property value each, about 1 KB an
        // item: more than 4 MiB, the first limit. (Few and large, so that the test stays cheap:
        // the tests of this target start together and share their threads.)
        let value = String(repeating: "x", count: 900)
        let items = (0..<1000).map { #"{"key":"local-\#($0)","path":"/w/items/\#($0)/project.json","properties":{"text":"\#(value)"}}"# }
            .joined(separator: ",")
        let playlists = (0..<5).map { #"{"name":"P\#($0)","playlist":{"name":"P\#($0)","items":[\#(items)]}}"# }.joined(separator: ",")
        let text = #"{"playlists":[\#(playlists)],"recent":[]}"#
        #expect(text.utf8.count > 4 << 20 && text.utf8.count < AgentCatalogue.maximumBytes, "\(text.utf8.count) bytes")
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(reader.refresh().playlists.count == 5)
        #expect(reader.state == CatalogueState(file: "ok", playlists: 5, recent: 0), "\(reader.state)")
        #expect(reader.catalogue.playlists.allSatisfy { if case .playlist(let spec) = $0.choice { return spec.items.count == 1000 } else { return false } })
        // Above the limit it is refused by its size, without being read: a file of holes.
        try FileManager.default.removeItem(at: file)
        #expect(FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]))
        #expect(truncate(file.path, off_t(AgentCatalogue.maximumBytes + 1)) == 0)
        #expect(reader.refresh() == .empty && reader.state.file == "unreadable")
        #expect(reader.state.problem == "it is larger than \(AgentCatalogue.maximumBytes) bytes", "\(String(describing: reader.state.problem))")
        try FileManager.default.removeItem(at: file)
        #expect(reader.refresh() == .empty && reader.state.file == "missing")
    }

    @Test func whatIsCheckedIsWhatIsReadAndNothingButAPlainFileIsOpened() throws {
        let scratch = try Scratch()
        let file = scratch.url.appendingPathComponent(AgentCatalogue.fileName)
        let reader = CatalogueReader(directory: scratch.url)
        let good = #"{"recent":[{"title":"One","kind":"wallpaper","payload":{"path":"/w/one"}}]}"#
        // A pipe in its place: never opened (opening one would wait for a writer).
        #expect(mkfifo(file.path, 0o600) == 0)
        let began = Date()
        #expect(reader.refresh() == .empty && reader.state.problem == "it is not a regular file")
        #expect(Date().timeIntervalSince(began) < 2)
        try FileManager.default.removeItem(at: file)
        // A folder, and a link to a good file.
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(reader.refresh() == .empty && reader.state.problem == "it is not a regular file")
        try FileManager.default.removeItem(at: file)
        let elsewhere = scratch.url.appendingPathComponent("elsewhere.json")
        try Data(good.utf8).write(to: elsewhere)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: elsewhere.path)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
        #expect(reader.refresh() == .empty && reader.state.problem == "it is not a regular file")
        try FileManager.default.removeItem(at: file)
        // A file nobody may read.
        try Data(good.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        #expect(reader.refresh() == .empty && reader.state.problem == "it cannot be read")
        try FileManager.default.removeItem(at: file)
        // The descriptor's own reading: everything, and at most one byte more than the limit.
        try Data(good.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(reader.refresh().recent.count == 1 && reader.state.file == "ok")
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        #expect(descriptor >= 0)
        defer { close(descriptor) }
        #expect(CatalogueReader.read(descriptor, atMost: 1 << 20) == Data(good.utf8))
        #expect(lseek(descriptor, 0, SEEK_SET) == 0)
        #expect(CatalogueReader.read(descriptor, atMost: 10)?.count == 11, "one byte more than the limit says that it does not fit")
    }

    // MARK: The help

    @Test func theHelpNamesEveryPlaybackOption() {
        let usage = ClientInvocation.usage
        for name in PlaybackOptions.names {
            #expect(usage.contains(name + "=") || usage.contains("|" + name + "=") || usage.contains(name + "|"), "the help does not name the option \(name)")
        }
        for text in ["scaling=fill|fit|stretch|center|free", "position=0..100", "panX=0..100", "panY=0..100", "zoom=10..1000", "audio=true|false",
                     "rate=0.1..4"] {
            #expect(usage.contains(text), "the help lacks \(text)")
        }
    }
}
