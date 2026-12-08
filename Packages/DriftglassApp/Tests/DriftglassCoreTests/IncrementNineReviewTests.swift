import Foundation
import Testing
@testable import DriftglassCore

// The review of the increment 9 window side: the batch wording follows what LibraryKit decided
// (a line the console cut, the line limit, a «single» found from trial lines that brought
// nothing), the regular look queues no library work behind a running transfer, Russian numbers
// agree, the two new uses of `unsupported` have words of their own, every note of a long list is
// named, and preset and settings notes read as the wallpaper's title. Every value is invented.

/// True when the task ends within `seconds` (looked at by short sleeps, so a task that never ends
/// does not hold the test).
@MainActor
func finishes(_ task: Task<Void, Never>, within seconds: Double) async -> Bool {
    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }
    let flag = Flag()
    Task { await task.value; flag.set() }
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline, !flag.isSet { try? await Task.sleep(nanoseconds: 10_000_000) }
    return flag.isSet
}

/// A `ConsoleBatchCheck` as LibraryKit returns it (the type has no public initialiser).
func decodedCheck(_ outcome: String, ids: [String], seen: [String], calibration: ConsoleCalibration) throws -> ConsoleBatchCheck {
    let object: [String: Any] = [
        "workshopIDs": ids, "copiedAt": 1_700_000_000, "seen": seen, "missing": ids.filter { !seen.contains($0) }, "outcome": outcome,
        "calibration": try JSONSerialization.jsonObject(with: JSONEncoder().encode(calibration)), "changed": true,
    ]
    return try JSONDecoder().decode(ConsoleBatchCheck.self, from: JSONSerialization.data(withJSONObject: object))
}

@Suite @MainActor struct ConsoleBatchReviewTests {
    func fixture() async throws -> (ModelFixture, [String]) {
        let fixture = try ModelFixture(items: false, web: sizedWeb())
        let ids = ["701", "702", "703", "704", "705"]
        for id in ids { try fixture.world.want(id) }
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.refreshMetadata)
        #expect(fixture.model.wanted.fitCount == 5)
        return (fixture, ids)
    }

    func commands(_ line: String) -> [String] {
        line.components(separatedBy: "; ").compactMap { $0.split(separator: " ").last.map(String.init) }
    }

    @Test func aTrialLineTheConsoleCutSaysHowManyArrivedAndTheLimit() async throws {
        let (fixture, _) = try await fixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.execute(.copyConsoleBatch)
        let first = commands(fixture.recorder.copied.last ?? "")
        #expect(first.count == 3)
        // Only the first two of the three were asked for after the copy.
        let now = Date().addingTimeInterval(1)
        try writeWorkshopLog(fixture.world, first.prefix(2).map { (now, "Download item \($0) requested by app") })
        await fixture.model.execute(.steamWatch)
        #expect(fixture.model.calibration.mode == .batches && fixture.model.calibration.lineLimit == 2 && fixture.model.pendingBatch == nil)
        #expect(fixture.model.message?.text == Text.consoleTakesBatches
            + ", но не длинные: из строки в 3 команды до Steam дошли только первые 2. Следующие пачки — до 2 команд; остальные команды той строки войдут в них.")
        #expect(fixture.model.message?.text.contains("все") == false && fixture.model.message?.text.contains("50") == false)
        let line = Text.calibrationLine(fixture.model.calibration, pending: nil)
        #expect(line.hasPrefix(Text.consoleTakesBatches + ": в одной строке до 2 команд. Строку длиннее консоль выполнила не до конца."), "\(line)")
        // The next copy holds two commands, not the two that are asked for.
        await fixture.model.execute(.copyConsoleBatch)
        let second = commands(fixture.recorder.copied.last ?? "")
        #expect(second.count == 2 && Set(second).isDisjoint(with: Set(first.prefix(2))))
        #expect(fixture.model.message?.text.hasPrefix("Скопирована пачка из 2 команд через «; »") == true)
    }

    @Test func trialLinesThatBroughtNothingSayNoneArrived() async throws {
        let (fixture, _) = try await fixture()
        defer { fixture.sandbox.remove() }
        // A log exists, with nothing of these ids.
        try writeWorkshopLog(fixture.world, [(Date().addingTimeInterval(-7200), "Download item 1 requested by app")])
        await fixture.model.execute(.copyConsoleBatch)
        #expect(fixture.model.pendingBatch?.workshopIDs.count == 3)
        // Ten minutes and a second later: one trial that brought nothing, nothing decided yet.
        fixture.world.clock.advance(Double(ConsoleCalibration.trialPatienceSeconds) + 1)
        await fixture.model.execute(.steamWatch)
        #expect(fixture.model.calibration.mode == .unknown && fixture.model.pendingBatch != nil)
        // A second trial line from another copy, again nothing after ten minutes.
        await fixture.model.execute(.copyConsoleBatch)
        #expect(fixture.model.pendingBatch?.workshopIDs.count == 3)
        fixture.world.clock.advance(Double(ConsoleCalibration.trialPatienceSeconds) + 1)
        await fixture.model.execute(.steamWatch)
        #expect(fixture.model.calibration.mode == .single && fixture.model.pendingBatch == nil)
        let message = fixture.model.message?.text ?? ""
        #expect(message == Text.consoleTakesOne
            + ": ни одна команда пробных строк не дошла до Steam за 10 минут после копирования. Дальше копируется по одной команде. Если пробные строки просто не вставлялись в консоль, нажмите «Сбросить».")
        #expect(!message.contains("первая"))
        // The next copy is one command.
        await fixture.model.execute(.copyConsoleBatch)
        #expect(commands(fixture.recorder.copied.last ?? "").count == 1 && fixture.model.message?.text.hasPrefix("Скопирована команда загрузки") == true)
    }

    @Test func theWordsFollowTheCheckAndTheNumbersAgree() throws {
        let five = ["1", "2", "3", "4", "5"]
        let whole = try decodedCheck("batches", ids: five, seen: five, calibration: ConsoleCalibration(mode: .batches))
        #expect(Text.batchFound(whole) == Text.consoleTakesBatches + ": до Steam дошли все команды строки (5 из 5). Следующие пачки — до 50 команд.")
        let limited = try decodedCheck("batches", ids: five, seen: five, calibration: ConsoleCalibration(mode: .batches, lineLimit: 21))
        #expect(Text.batchFound(limited).hasSuffix("Следующие пачки — до 21 команды."))
        let first = try decodedCheck("single", ids: five, seen: ["1"], calibration: ConsoleCalibration(mode: .single))
        #expect(Text.batchFound(first) == Text.consoleTakesOne + ": из строки в 5 команд до Steam дошла только первая. Дальше копируется по одной; остальные команды той строки войдут в следующие.")
        let none = try decodedCheck("single", ids: ["1", "2", "3"], seen: [], calibration: ConsoleCalibration(mode: .single))
        #expect(Text.batchFound(none).contains("ни одна команда пробных строк не дошла"))
        #expect(Text.calibrationLine(ConsoleCalibration(mode: .batches, lineLimit: 31), pending: nil).hasPrefix(Text.consoleTakesBatches + ": в одной строке до 31 команды."))
        let pending = PendingConsoleBatch(workshopIDs: (1...21).map(String.init), copiedAt: Date())
        #expect(Text.calibrationLine(ConsoleCalibration(), pending: pending).contains("о пачке из 21 команды,"))
        var batch = ConsoleBatch()
        batch.workshopIDs = (1...22).map(String.init)
        #expect(Text.copiedBatch(batch).hasPrefix("Скопирована пачка из 22 команд через «; »"))
        batch.workshopIDs = (1...41).map(String.init)
        #expect(Text.copiedBatch(batch).hasPrefix("Скопирована пачка из 41 команды через «; »"))
        // The rule itself.
        let words = [0, 1, 2, 4, 5, 11, 12, 14, 21, 22, 25, 101, 111, 112].map { Text.plural($0, "a", "b", "c") }
        #expect(words == ["c", "a", "b", "b", "c", "c", "c", "c", "a", "b", "c", "a", "c", "c"])
    }
}

@Suite @MainActor struct SteamWatchDuringTransferTests {
    @Test func ticksDuringALongCopyQueueNothingBehindIt() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        let tree = WindowsTree(fixture.sandbox)
        try tree.make()
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.windowsScan([tree.root.path]))
        // The transfer holds the library queue (its free-space reading waits).
        fixture.world.space.hold()
        fixture.model.perform(.windowsTransfer)
        #expect(await fixture.world.space.waitUntilHolding())
        // The first tick's look waits in the queue behind the transfer, as it always did.
        let first = fixture.model.perform(.steamWatch)
        for _ in 0..<400 where !fixture.model.steamLookRunning { try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(fixture.model.steamLookRunning)
        // Later ticks end at once: nothing more waits for the library.
        var later: [Task<Void, Never>] = []
        for _ in 0..<3 { later.append(fixture.model.perform(.steamWatch)) }
        for task in later { #expect(await finishes(task, within: 3)) }
        #expect(!(await finishes(first, within: 0.2)))
        fixture.world.space.release()
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.windows.result?.isComplete == true && !fixture.model.steamLookRunning && fixture.model.steamChecked)
    }
}

@Suite @MainActor struct WindowsNoteReviewTests {
    func mask(_ path: String) -> String { path }

    @Test func aWallpaperOutOfPlaceNamesTheRemedy() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        let scene = "deep-copy/Old copies/2019/MyScene"
        try fixture.sandbox.file("\(scene)/project.json", #"{"type":"video","file":"a.mp4","title":"Глубокие"}"#)
        try fixture.sandbox.file("\(scene)/a.mp4", String(repeating: "v", count: 512))
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.windowsScan([fixture.sandbox.root.appendingPathComponent("deep-copy").path]))
        let notes = fixture.model.windows.scan?.notes ?? []
        let note = try #require(notes.first { $0.code == .unsupported && $0.subject == "MyScene" }, "\(notes)")
        #expect(Text.windowsNoteReason(note) == Text.windowsWallpaperOutOfPlace)
        let lines = WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask).sections.flatMap(\.lines).map(\.text)
        #expect(lines.contains { $0.hasSuffix("MyScene: " + Text.windowsWallpaperOutOfPlace + ".") }, "\(lines)")
        #expect(!lines.contains { $0.contains(Text.windowsNoteReason(.unsupported)) })
    }

    @Test func aCutPlaylistAndTheConfigsOwnWordsKeepTheirReasons() {
        let playlists: Set<String> = ["Длинный"]
        let cut = WindowsNote(.unsupported, path: "/c/config.json", subject: "Длинный", "x")
        #expect(Text.windowsNoteLine(cut, titles: [:], playlists: playlists, mask: mask) == "Плейлист «Длинный»: \(Text.windowsPlaylistCut).")
        let profile = WindowsNote(.unsupported, path: "/c/config.json", subject: "profile", "x")
        #expect(Text.windowsNoteLine(profile, titles: [:], playlists: playlists, mask: mask) == "«profile»: \(Text.windowsNoteReason(.unsupported)).")
        let stock = WindowsNote(.unsupported, path: "/c/assets/x", subject: "stock:x", "x")
        #expect(Text.windowsNoteReason(stock) == Text.windowsNoteReason(.unsupported))
        #expect(Set([Text.windowsWallpaperOutOfPlace, Text.windowsPlaylistCut]).isDisjoint(with: Set(WindowsNote.Code.allCases.map(Text.windowsNoteReason))))
    }

    @Test func everyNoteOfALongListIsNamedAndTheWarningsComeFirst() {
        var notes: [WindowsNote] = []
        for index in 0..<120 { notes.append(WindowsNote(.notAnID, path: "/copy/x/folder-\(index)", "x")) }
        for index in 0..<30 { notes.append(WindowsNote(.doesNotFit, path: "/copy/431960/\(900 + index)", subject: "workshop:\(900 + index)", "x")) }
        for index in 0..<15 { notes.append(WindowsNote(.waitsForDownload, subject: "workshop:\(1900 + index)", "x")) }
        let lines = WindowsTransferView.noteLines(notes, titles: ["workshop:900": "Первые"], mask: mask)
        #expect(lines.count == 42)
        #expect(lines.prefix(30).allSatisfy { $0.isWarning && $0.text.hasSuffix(Text.windowsNoteReason(.doesNotFit) + ".") })
        #expect(lines[0].text == "«Первые»: \(Text.windowsNoteReason(.doesNotFit)).")
        #expect(lines[30].text == "/copy/x/folder-0: \(Text.windowsNoteReason(.notAnID)).")
        #expect(lines[40].text == Text.windowsNotesMore(110, reason: Text.windowsNoteReason(.notAnID)) && !lines[40].isWarning)
        #expect(lines[41].text == Text.windowsNotesMore(15, reason: Text.windowsNoteReason(.waitsForDownload)))
        let named = lines.map(\.text).joined(separator: "\n") + "\n" + lines.compactMap(\.detail).joined(separator: "\n")
        #expect((0..<120).allSatisfy { named.contains("/copy/x/folder-\($0)\n") || named.hasSuffix("/copy/x/folder-\($0)") || named.contains("/copy/x/folder-\($0):") })
        #expect((0..<15).allSatisfy { named.contains("Обои Мастерской \(1900 + $0)") })
        #expect(lines[40].detail?.components(separatedBy: "\n").count == 110)
    }

    @Test func presetAndSettingsNotesReadAsTheWallpapersTitle() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        let tree = WindowsTree(fixture.sandbox)
        try tree.make()
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.windowsScan([tree.root.path]))
        await fixture.model.execute(.windowsTransfer)
        let result = try #require(fixture.model.windows.result)
        let titles = WindowsTransferView.titles(result.scan, copied: result.copied)
        let page = WindowsTree.page
        #expect(Text.windowsNoteLine(WindowsNote(.keptExisting, subject: "\(page):Утро", "x"), titles: titles, mask: mask)
            == "Пресет «Утро» обоев «Часы»: \(Text.windowsNoteReason(.keptExisting)).")
        #expect(Text.windowsNoteLine(WindowsNote(.notDeclared, subject: "\(page).volume", "x"), titles: titles, mask: mask)
            == "«Часы», свойство «volume»: \(Text.windowsNoteReason(.notDeclared)).")
        let own = try #require(result.copied.first { $0.reference.hasPrefix("own:") })
        #expect(Text.windowsNoteLine(WindowsNote(.keptExisting, subject: own.key, "x"), titles: titles, mask: mask)
            == "«Моё озеро»: \(Text.windowsNoteReason(.keptExisting)).")
        // The same files again: the settings of «Часы» are kept, and the sheet says so by title.
        await fixture.model.execute(.windowsScan([tree.root.path]))
        await fixture.model.execute(.windowsTransfer)
        let again = try #require(fixture.model.windows.result)
        #expect(again.skipped.contains { $0.code == .keptExisting && $0.subject == page }, "\(again.skipped)")
        let skipped = WindowsTransferView.make(fixture.model.windows, agentAnswers: true, mask: mask)
            .sections.first { $0.title == Text.windowsSkippedTitle }?.lines.map(\.text) ?? []
        #expect(skipped.contains("«Часы»: \(Text.windowsNoteReason(.keptExisting))."), "\(skipped)")
        #expect(!skipped.contains { $0.hasPrefix("«\(page)") })
    }
}
