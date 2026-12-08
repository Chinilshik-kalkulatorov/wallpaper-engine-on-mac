import Foundation
import Testing
@testable import AgentCore

/// Playlists without a screen and without the real clock: the request object, the order, the
/// failures and the schedule, driven with clock readings of the tests' own.
/// Equal to a hundredth of a second (the calendar's arithmetic is in floating point).
func near(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < 0.01
}

@Suite("Playlists")
struct PlaylistTests {
    static let start = PlaylistClockReading(wall: 1_800_000_000, monotonic: 5_000)
    static let utc = TimeZone(identifier: "UTC")!

    static func items(_ count: Int) -> [[String: Any]] {
        (0..<count).map { ["key": "k\($0)", "path": "/w/\($0)"] }
    }

    static func spec(_ object: [String: Any]) throws -> PlaylistSpec {
        try PlaylistSpec.parse(object).get()
    }

    static func spec(count: Int, order: PlaylistOrder = .sequence, mode: PlaylistMode = .manual, interval: Int? = nil,
                     times: [String] = [], start: Int? = nil) -> PlaylistSpec {
        PlaylistSpec(name: "P", items: (0..<count).map { PlaylistItem(key: "k\($0)", path: "/w/\($0)") }, order: order, mode: mode,
                     interval: interval, times: times, start: start)
    }

    // MARK: The request

    @Test func aFullPlaylistObjectIsRead() throws {
        let spec = try Self.spec([
            "name": "Вечер", "order": "shuffle", "mode": "daily", "times": ["20:30", "08:00", "20:30"],
            "transition": "fade", "transitionSeconds": 2.5, "start": 1,
            "items": [["key": "a", "path": "/a", "muted": false, "properties": ["speed": 2], "allowNetwork": true,
                       "options": ["volume": 0.5, "fps": 24], "engine": "WM"],
                      ["key": "b", "path": "/b"]],
        ])
        #expect(spec.name == "Вечер" && spec.order == .shuffle && spec.mode == .daily && spec.transition == .fade)
        #expect(spec.times == ["08:00", "20:30"], "sorted, without repeats")
        #expect(spec.transitionSeconds == 2.5 && spec.start == 1 && spec.interval == nil)
        #expect(spec.items[0] == PlaylistItem(key: "a", path: "/a", muted: false, properties: ["speed": .number(2)], allowNetwork: true,
                                              options: OptionChanges(volume: 0.5, fps: 24), engine: "wm"))
        #expect(spec.items[1] == PlaylistItem(key: "b", path: "/b"), "an item takes the defaults of `set`")
        // What the client sends comes back the same.
        #expect(try PlaylistSpec.parse(spec.jsonObject).get() == spec)
    }

    @Test func theDefaultsAreSequenceManualAndNoTransition() throws {
        let spec = try Self.spec(["name": "", "items": Self.items(1)])
        #expect(spec.order == .sequence && spec.mode == .manual && spec.transition == .none)
        #expect(spec.transitionSeconds == 1 && spec.start == nil && spec.fadeSeconds == nil)
        // A field for another mode is left alone.
        let timer = try Self.spec(["name": "t", "items": Self.items(2), "mode": "timer", "interval": 10, "times": ["nonsense"]])
        #expect(timer.interval == 10 && timer.times.isEmpty)
    }

    @Test func aWrongPlaylistIsRefusedWithItsCode() {
        func refusal(_ object: [String: Any]) -> (String, String) {
            switch PlaylistSpec.parse(object) {
            case .success: return ("ok", "")
            case .failure(let failure): return (failure.code.rawValue, failure.message)
            }
        }
        let items = Self.items(3)
        #expect(refusal(["items": items]).0 == "bad-request")
        #expect(refusal(["name": "x"]).0 == "bad-request")
        #expect(refusal(["name": "x", "items": []]) == ("invalid-property", "a playlist has 1 to 1000 items, not 0"))
        #expect(refusal(["name": "x", "items": Self.items(1001)]).0 == "invalid-property")
        #expect(refusal(["name": "x", "items": items, "order": "random"]) == ("bad-request", "field \"order\" takes sequence, shuffle"))
        #expect(refusal(["name": "x", "items": items, "mode": "timer"]).0 == "bad-request")
        #expect(refusal(["name": "x", "items": items, "mode": "timer", "interval": 9]).0 == "invalid-property")
        #expect(refusal(["name": "x", "items": items, "mode": "timer", "interval": 86_401]).0 == "invalid-property")
        #expect(refusal(["name": "x", "items": items, "mode": "timer", "interval": 60.5]).0 == "invalid-property")
        #expect(refusal(["name": "x", "items": items, "mode": "daily"]).0 == "bad-request")
        #expect(refusal(["name": "x", "items": items, "mode": "daily", "times": []]).0 == "invalid-property")
        for time in ["24:00", "7:00", "07:60", "0700", "07:00:00", " 07:00", "٠٧:٠٠"] {
            #expect(refusal(["name": "x", "items": items, "mode": "daily", "times": [time]]).0 == "invalid-property", "\(time)")
        }
        #expect(refusal(["name": "x", "items": items, "transitionSeconds": 0.1]).0 == "invalid-property")
        #expect(refusal(["name": "x", "items": items, "transitionSeconds": 5.5]).0 == "invalid-property")
        #expect(refusal(["name": "x", "items": items, "start": 3]).0 == "invalid-property")
        #expect(refusal(["name": "x", "items": [["key": "a", "path": "relative"]]]) == ("bad-request", "item 0: field \"path\" must be an absolute path"))
        #expect(refusal(["name": "x", "items": [["path": "/a"]]]).0 == "bad-request")
        #expect(refusal(["name": "x", "items": [["key": "a", "path": "/a", "options": ["fps": 500]]]]).0 == "invalid-property")
        #expect(refusal(["name": "x", "items": [["key": "a", "path": "/a", "options": ["speed": 1]]]]).0 == "bad-request")
        #expect(refusal(["name": "x", "items": [["key": "a", "path": "/a", "muted": "no"]]]).0 == "bad-request")
    }

    @Test func aNullOptionInAnItemIsTheDefault() throws {
        let spec = try Self.spec(["name": "x", "items": [["key": "a", "path": "/a", "options": ["fps": NSNull(), "volume": 0.5]]]])
        #expect(spec.items[0].options == OptionChanges(volume: 0.5))
    }

    @Test func theRequestLineGoesBothWays() throws {
        let line = #"{"request":"set-playlist","display":3,"playlist":{"name":"N","items":[{"key":"a","path":"/a"}],"mode":"timer","interval":600}}"#
        let request = try ControlRequest.parse(line: line).get()
        guard case .setPlaylist(let spec, let display) = request else { Issue.record("\(request)"); return }
        #expect(display == 3 && spec.interval == 600 && spec.items.count == 1)
        #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
        #expect(try ControlRequest.parse(line: #"{"request":"next","display":2}"#).get() == .next(display: 2))
        #expect(try ControlRequest.parse(line: #"{"request":"previous"}"#).get() == .previous(display: nil))
        if case .failure(let error) = ControlRequest.parse(line: #"{"request":"set-playlist"}"#) {
            #expect(error.code == .badRequest)
        } else {
            Issue.record("a set-playlist without a playlist was taken")
        }
        if case .failure(let error) = ControlRequest.parse(line: #"{"request":"set-playlist","playlist":{"name":"x","items":[]}}"#) {
            #expect(error.code == .invalidProperty)
        } else {
            Issue.record("an empty playlist was taken")
        }
    }

    // MARK: Order

    @Test func sequenceGoesRoundAndBack() {
        var runner = PlaylistRunner(spec: Self.spec(count: 3), at: Self.start, seed: 1)
        #expect(runner.current == 0)
        runner.shown()
        var seen: [Int] = []
        for _ in 0..<4 {
            seen.append(runner.step(.next))
            runner.shown()
        }
        #expect(seen == [1, 2, 0, 1])
        let value1 = runner.step(.previous)
        #expect(value1 == 0)
        runner.shown()
        let value2 = runner.step(.previous)
        #expect(value2 == 2)
        runner.shown()
        let value3 = runner.step(.next)
        #expect(value3 == 0, "next comes forward again over what previous went back")
        runner.shown()
        let value4 = runner.step(.next)
        #expect(value4 == 1)
    }

    @Test func shuffleShowsEveryItemOnceBeforeAnyRepeatsAndNeverOneTwiceInARow() {
        for count in [2, 3, 5, 12] {
            for seed in UInt64(1)...40 {
                var runner = PlaylistRunner(spec: Self.spec(count: count, order: .shuffle), at: Self.start, seed: seed)
                runner.shown()
                var shown = [runner.current]
                for _ in 0..<(count * 6 - 1) {
                    shown.append(runner.step(.next))
                    runner.shown()
                }
                for round in stride(from: 0, to: shown.count, by: count) {
                    let slice = shown[round..<min(round + count, shown.count)]
                    #expect(Set(slice).count == slice.count, "count \(count) seed \(seed): a repeat inside a round \(shown)")
                    #expect(slice.count < count || Set(slice) == Set(0..<count))
                }
                for index in 1..<shown.count {
                    #expect(shown[index] != shown[index - 1], "count \(count) seed \(seed): twice in a row \(shown)")
                }
            }
        }
    }

    @Test func shuffleBeginsWithTheStartItemAndGoesBackThroughWhatShowed() {
        var runner = PlaylistRunner(spec: Self.spec(count: 6, order: .shuffle, start: 4), at: Self.start, seed: 7)
        #expect(runner.current == 4 && runner.round.first == 4)
        runner.shown()
        let second = runner.step(.next); runner.shown()
        let third = runner.step(.next); runner.shown()
        let value5 = runner.step(.previous)
        #expect(value5 == second)
        runner.shown()
        let value6 = runner.step(.previous)
        #expect(value6 == 4)
        runner.shown()
        let value7 = runner.step(.next)
        #expect(value7 == second)
        runner.shown()
        let value8 = runner.step(.next)
        #expect(value8 == third)
        runner.shown()
        let fourth = runner.step(.next)
        #expect(![4, second, third].contains(fourth), "the round goes on with an item it has not had")
    }

    @Test func aSingleItemIsAllThereIs() {
        var runner = PlaylistRunner(spec: Self.spec(count: 1, order: .shuffle), at: Self.start, seed: 3)
        runner.shown()
        let forward = runner.step(.next)
        let backward = runner.step(.previous)
        #expect(forward == 0 && backward == 0)
    }

    @Test func theShuffledOrderComesBackAfterARestart() throws {
        var runner = PlaylistRunner(spec: Self.spec(count: 8, order: .shuffle), at: Self.start, seed: 99)
        runner.shown()
        _ = runner.step(.next); runner.shown()
        let saved = try JSONDecoder().decode(PlaylistRunner.self, from: JSONEncoder().encode(runner))
        var again = saved
        var original = runner
        for _ in 0..<20 {
            let one = again.step(.next), other = original.step(.next)
            #expect(one == other)
            again.shown(); original.shown()
        }
    }

    // MARK: Failures

    @Test func aFailedItemIsSkippedAndAFailedRoundIsSeen() {
        var runner = PlaylistRunner(spec: Self.spec(count: 3), at: Self.start, seed: 1)
        runner.shown()
        runner.step(.next)
        runner.failed(code: "not-found", error: "gone")
        #expect(!runner.roundFailed && runner.failures.map(\.key) == ["k1"] && runner.showingKey == nil)
        runner.step(.next)
        runner.shown()
        #expect(runner.current == 2 && runner.failures.map(\.key) == ["k1"] && runner.showingKey == "k2")
        let value9 = runner.step(.previous)
        #expect(value9 == 0, "previous goes back to what showed, not to the failed item")
        // Every item fails once in a row: the round failed.
        runner.failed(code: "a", error: "1")
        runner.step(.next); runner.failed(code: "b", error: "2")
        runner.step(.next); runner.failed(code: "c", error: "3")
        #expect(runner.roundFailed)
        // The last round is the last three attempts: k0 twice (its latest text counts) and k2;
        // k1 failed four attempts ago and is not in it any more.
        #expect(runner.failures.map(\.key) == ["k2", "k0"])
        #expect(runner.failures.map(\.code) == ["b", "c"], "the latest failure of an item replaces its earlier one")
        // A later round: the items that showed leave the list, older failures fall out of it.
        runner.step(.next); runner.shown()
        #expect(!runner.roundFailed && !runner.failures.contains { $0.key == runner.currentItem.key })
        runner.step(.next); runner.shown()
        runner.step(.next); runner.shown()
        runner.step(.next); runner.shown()
        #expect(runner.failures.isEmpty)
    }

    // MARK: A new list while it plays

    @Test func aNewListKeepsTheItemThatShowsAndTheTimeWhenTheScheduleIsTheSame() {
        let reading = Self.start
        var runner = PlaylistRunner(spec: Self.spec(count: 3, mode: .timer, interval: 100), at: reading, seed: 1)
        runner.shown()
        runner.step(.next); runner.shown()  // k1 shows
        runner.schedule.observe(at: reading, seen: true, timeZone: Self.utc)
        runner.schedule.observe(at: reading.advanced(by: 40), seen: true, timeZone: Self.utc)
        var bigger = Self.spec(count: 5, mode: .timer, interval: 100)
        bigger.items.swapAt(0, 1)  // k1 is at index 0 now
        let value10 = runner.replace(with: bigger, at: reading.advanced(by: 40), timeZone: Self.utc)
        #expect(value10)
        #expect(runner.current == 0 && runner.showingKey == "k1" && runner.count == 5)
        #expect(runner.schedule.secondsUntilChange(at: reading.advanced(by: 40)) == 60, "the time left is kept")
        // Another interval starts the count again; a list without the key shows its start.
        let value11 = runner.replace(with: Self.spec(count: 5, mode: .timer, interval: 200), at: reading.advanced(by: 50), timeZone: Self.utc)
        #expect(value11)
        #expect(runner.schedule.secondsUntilChange(at: reading.advanced(by: 50)) == 200)
        var other = Self.spec(count: 2)
        other.items = [PlaylistItem(key: "x", path: "/x"), PlaylistItem(key: "y", path: "/y")]
        other.start = 1
        let value12 = runner.replace(with: other, at: reading, timeZone: Self.utc)
        #expect(!value12)
        #expect(runner.current == 1 && runner.showingKey == nil)
        // A start that names another item than the one that shows wins.
        var named = Self.spec(count: 3)
        named.start = 2
        var showing = PlaylistRunner(spec: Self.spec(count: 3), at: reading, seed: 1)
        showing.shown()
        let value13 = showing.replace(with: named, at: reading, timeZone: Self.utc)
        #expect(!value13 && showing.current == 2)
    }

    // MARK: Time

    @Test func aTimerCountsOnlyTheTimeTheWallpaperIsSeen() {
        var schedule = PlaylistSchedule(spec: Self.spec(count: 2, mode: .timer, interval: 600), at: Self.start, timeZone: Self.utc)
        var now = Self.start
        schedule.observe(at: now, seen: true, timeZone: Self.utc)
        now = now.advanced(by: 500)
        #expect(schedule.secondsUntilChange(at: now) == 100 && !schedule.isDue)
        schedule.observe(at: now, seen: false, timeZone: Self.utc)   // covered
        now = now.advanced(by: 3600)
        schedule.observe(at: now, seen: false, timeZone: Self.utc)
        #expect(!schedule.isDue && near(schedule.secondsUntilChange(at: now), 100), "a held display does not fall due")
        #expect(schedule.wakeUp(at: now) == nil, "nothing to wake for while it is not seen")
        schedule.observe(at: now, seen: true, timeZone: Self.utc)
        #expect(schedule.wakeUp(at: now) == 100)
        now = now.advanced(by: 100)
        schedule.observe(at: now, seen: true, timeZone: Self.utc)
        #expect(schedule.isDue)
        schedule.restart(at: now, timeZone: Self.utc)
        #expect(!schedule.isDue && schedule.secondsUntilChange(at: now.advanced(by: 1)) == 599)
    }

    /// 2026-11-26 is a Thursday; the times are UTC.
    static let morning = PlaylistClockReading(wall: ISO8601DateFormatter().date(from: "2026-11-26T07:00:00Z")!.timeIntervalSince1970,
                                              monotonic: 10_000)

    @Test func aDailyTimeThatPassesWhileHeldChangesOnceWhenSeen() {
        let spec = Self.spec(count: 3, mode: .daily, times: ["08:00", "12:00", "20:00"])
        var schedule = PlaylistSchedule(spec: spec, at: Self.morning, timeZone: Self.utc)
        #expect(schedule.secondsUntilChange(at: Self.morning) == 3600)
        schedule.observe(at: Self.morning, seen: false, timeZone: Self.utc)
        // 08:00 and 12:00 pass while the desktop is covered.
        let later = Self.morning.advanced(by: 6 * 3600)
        schedule.observe(at: later, seen: false, timeZone: Self.utc)
        #expect(schedule.isDue && near(schedule.secondsUntilChange(at: later), 0))
        // Seen again: one change, then the next time is 20:00.
        schedule.observe(at: later, seen: true, timeZone: Self.utc)
        schedule.restart(at: later, timeZone: Self.utc)
        #expect(!schedule.isDue && near(schedule.secondsUntilChange(at: later), 7 * 3600))
    }

    @Test func aDailyTimeThatPassesDuringSleepIsOneChangeAfterTheWake() {
        // During sleep both clocks move (the monotonic clock is CLOCK_MONOTONIC, which counts sleep).
        var schedule = PlaylistSchedule(spec: Self.spec(count: 2, mode: .daily, times: ["08:00"]), at: Self.morning, timeZone: Self.utc)
        schedule.observe(at: Self.morning, seen: true, timeZone: Self.utc)
        schedule.observe(at: Self.morning, seen: false, timeZone: Self.utc)   // asleep
        let wake = Self.morning.advanced(by: 30 * 3600)                      // 08:00 twice
        schedule.observe(at: wake, seen: false, timeZone: Self.utc)
        #expect(schedule.isDue)
        schedule.restart(at: wake, timeZone: Self.utc)
        #expect(near(schedule.secondsUntilChange(at: wake), 19 * 3600), "the next 08:00 after the wake at 13:00")
    }

    @Test func aClockThatIsSetIsNotTimeThatPassed() {
        let spec = Self.spec(count: 2, mode: .daily, times: ["08:00"])
        // Forward past 08:00: the next time is worked out from the new clock, nothing changes.
        var forward = PlaylistSchedule(spec: spec, at: Self.morning, timeZone: Self.utc)
        forward.observe(at: Self.morning, seen: true, timeZone: Self.utc)
        var set = Self.morning
        set.wall += 3 * 3600
        set.monotonic += 1
        forward.observe(at: set, seen: true, timeZone: Self.utc)
        #expect(!forward.isDue && near(forward.secondsUntilChange(at: set), 22 * 3600))
        // Back by a day: no change either; 08:00 of that day is next.
        var back = PlaylistSchedule(spec: spec, at: Self.morning, timeZone: Self.utc)
        back.observe(at: Self.morning, seen: true, timeZone: Self.utc)
        var earlier = Self.morning
        earlier.wall -= 24 * 3600 - 1800
        back.observe(at: earlier, seen: true, timeZone: Self.utc)
        #expect(!back.isDue && near(back.secondsUntilChange(at: earlier), 1800))
        // A small correction (a time server) is ordinary time: 08:00 passes and the change is due.
        var corrected = PlaylistSchedule(spec: spec, at: Self.morning, timeZone: Self.utc)
        corrected.observe(at: Self.morning, seen: true, timeZone: Self.utc)
        var near = Self.morning.advanced(by: 3590)
        near.wall += 30
        corrected.observe(at: near, seen: true, timeZone: Self.utc)
        #expect(corrected.isDue)
    }

    @Test func aTimeZoneChangeWorksTheNextTimeOutAgain() {
        var schedule = PlaylistSchedule(spec: Self.spec(count: 2, mode: .daily, times: ["08:00"]), at: Self.morning, timeZone: Self.utc)
        schedule.observe(at: Self.morning, seen: true, timeZone: Self.utc)
        // 07:00 UTC is 12:00 in Tashkent (UTC+5): 08:00 there passed already today, nothing is due.
        let tashkent = TimeZone(identifier: "Asia/Tashkent")!
        let now = Self.morning.advanced(by: 60)
        schedule.observe(at: now, seen: true, timeZone: tashkent)
        #expect(!schedule.isDue && schedule.timeZone == "Asia/Tashkent")
        #expect(near(schedule.secondsUntilChange(at: now), 20 * 3600 - 60))
    }

    @Test func theNextOccurrenceKeepsTheLocalTimeOverADaylightSavingChange() throws {
        // Berlin goes from UTC+1 to UTC+2 on 2026-03-29 at 02:00.
        let berlin = try #require(TimeZone(identifier: "Europe/Berlin"))
        let before = try #require(ISO8601DateFormatter().date(from: "2026-03-28T20:00:00Z")).timeIntervalSince1970
        let next = try #require(PlaylistSchedule.nextOccurrence(of: ["08:00"], after: before, in: berlin))
        #expect(Date(timeIntervalSince1970: next) == ISO8601DateFormatter().date(from: "2026-03-29T06:00:00Z"))
    }

    @Test func manualNeverFallsDue() {
        var schedule = PlaylistSchedule(spec: Self.spec(count: 2), at: Self.start, timeZone: Self.utc)
        schedule.observe(at: Self.start, seen: true, timeZone: Self.utc)
        schedule.observe(at: Self.start.advanced(by: 1e6), seen: true, timeZone: Self.utc)
        #expect(!schedule.isDue && schedule.secondsUntilChange(at: Self.start) == nil && schedule.wakeUp(at: Self.start) == nil)
    }

    @Test func theTimeSeenSurvivesARestartAndTheReadingsDoNot() throws {
        var runner = PlaylistRunner(spec: Self.spec(count: 2, mode: .timer, interval: 300), at: Self.start, seed: 1)
        runner.schedule.observe(at: Self.start, seen: true, timeZone: Self.utc)
        runner.schedule.observe(at: Self.start.advanced(by: 120), seen: false, timeZone: Self.utc)
        let data = try JSONEncoder().encode(runner)
        var restored = try JSONDecoder().decode(PlaylistRunner.self, from: data)
        #expect(restored.schedule.secondsUntilChange(at: PlaylistClockReading(wall: 0, monotonic: 0)) == 180)
        // A new run has new monotonic readings: they start from the time seen.
        let newRun = PlaylistClockReading(wall: Self.start.wall + 999, monotonic: 3)
        restored.schedule.observe(at: newRun, seen: true, timeZone: Self.utc)
        restored.schedule.observe(at: newRun.advanced(by: 180), seen: true, timeZone: Self.utc)
        #expect(restored.schedule.isDue)
    }

    // MARK: Status and saved state

    @Test func theStatusBlockSaysWhatTheContractNames() throws {
        var runner = PlaylistRunner(spec: Self.spec(count: 3, mode: .timer, interval: 60), at: Self.start, seed: 1)
        runner.shown()
        runner.step(.next)
        runner.failed(code: "not-found", error: "the path does not exist")
        runner.step(.next)
        runner.shown()
        let state = PlaylistState(runner: runner, at: Self.start)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        #expect(object["name"] as? String == "P" && object["count"] as? Int == 3 && object["index"] as? Int == 2)
        #expect(object["key"] as? String == "k2" && object["order"] as? String == "sequence" && object["mode"] as? String == "timer")
        #expect(object["interval"] as? Int == 60 && object["times"] == nil && object["transition"] as? String == "none")
        #expect(object["nextChangeSeconds"] as? Double == 60)
        #expect((object["failures"] as? [[String: Any]])?.first?["key"] as? String == "k1")
        #expect((object["failures"] as? [[String: Any]])?.first?["code"] as? String == "not-found")
        let manual = PlaylistState(runner: PlaylistRunner(spec: Self.spec(count: 1), at: Self.start), at: Self.start)
        #expect(manual.nextChangeSeconds == nil && manual.key == nil)
    }

    @Test func aPlaylistIsSavedPerDisplayAndEndedByASetOrAStop() throws {
        let runner = PlaylistRunner(spec: Self.spec(count: 2), at: Self.start, seed: 1)
        var state = PersistedState()
        state.recordPlaylist(runner, displayUUID: nil)
        #expect(state.entry(forDisplayUUID: "D")?.playlist == runner, "a display without its own entry takes the one for all")
        var moved = runner
        moved.shown()
        moved.step(.next)
        state.recordPlaylistState(moved, displayUUID: "D")
        #expect(state.entry(forDisplayUUID: "D")?.playlist?.current == 1)
        #expect(state.entry(forDisplayUUID: "E")?.playlist?.current == 0)
        // A set on D ends its playlist; one for all ends every playlist.
        state.recordSet(path: "/x", muted: true, displayUUID: "D")
        #expect(state.entry(forDisplayUUID: "D")?.playlist == nil && state.entry(forDisplayUUID: "D")?.path == "/x")
        state.recordPlaylistState(moved, displayUUID: "D")
        #expect(state.entry(forDisplayUUID: "D")?.path == "/x", "the state of a playlist that ended is not written back")
        state.recordStop(displayUUID: nil)
        #expect(state.entry(forDisplayUUID: "E") == nil)
        // Through the file.
        state.recordPlaylist(moved, displayUUID: "F")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dg-playlist-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try state.save(to: file)
        #expect(try PersistedState.load(from: file).entry(forDisplayUUID: "F")?.playlist == moved)
    }
}
