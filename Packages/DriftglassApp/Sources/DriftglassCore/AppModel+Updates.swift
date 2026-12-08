import Foundation
import LibraryKit

// Increment 11, round 3 with the amendment of 2026-12-02: «Обновления» and «Сверить подписки со
// Steam» read the Steam client, which updates and lists his items by itself, as on Windows. The
// window shows the badge «Обновление» on a tile whose newer copy the client holds or the Workshop
// knows, checks once a day and on «Проверить обновления», and imports; it never downloads.
// «Обновлять автоматически» (default on) decides whether the client's newer copy is swapped in by
// itself or waits for «Обновить».

extension AppModel {
    func executeUpdates(_ action: Action) async {
        switch action {
        case .checkUpdates:
            await checkUpdatesNow(daily: false)
        case .setAutomaticUpdates(let on):
            switch await library.run({ try $0.setAutomaticUpdates(on) }) {
            case .failure(let failure):
                fail(Text.settingsNotSaved(Text.failure(failure)))
            case .success:
                updates.automatic = on
                say(on ? Text.automaticUpdatesOn : Text.automaticUpdatesOff)
                // A held update is taken at the next look when the switch is back on.
                if on { _ = await steamLook(.watch, quiet: true) }
            }
        case .applyUpdate(let key):
            await applyUpdate(key: key)
        case .checkSubscriptions:
            await checkSubscriptions()
        default:
            break
        }
    }

    /// Reads «Обновлять автоматически» and the last check at the start.
    func readUpdateSettings() async {
        let now = today()
        guard case .success(let settings) = await library.run({ try $0.updateSettings(now: now) }) else { return }
        updates.automatic = settings.automatic
        updates.checkedAt = settings.checkedAt
        changed()
    }

    /// The marks of a look at the client (no network), onto the tiles.
    func noteUpdateMarks(_ marks: [UpdateMark]?) {
        guard let marks else { return }
        let byKey = Dictionary(marks.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        guard byKey != updates.marks else { return }
        updates.marks = byKey
        applyUpdateMarks()
        changed()
    }

    /// Puts the badge of each mark on its tile.
    func applyUpdateMarks() {
        guard !updates.marks.isEmpty || items.contains(where: { $0.updateBadge != nil }) else { return }
        items = items.map { entry in
            var entry = entry
            if let mark = updates.marks[entry.id] {
                entry.updateBadge = mark.state == .gone ? UpdateMark.goneText : UpdateMark.updateBadge
                entry.updateNote = mark.text
            } else {
                entry.updateBadge = nil
                entry.updateNote = nil
            }
            return entry
        }
    }

    /// Once a day, at a regular look at the client: the check of the Workshop. At most one a run
    /// starts by itself; a failed one stays due for the next run.
    func dailyUpdateCheckIfDue() async {
        guard dailyUpdateCheck, !updates.dailyCheckStarted, !updates.checking, !frozenForRemoval else { return }
        let now = today()
        guard case .success(let settings) = await library.run({ try $0.updateSettings(now: now) }), settings.due else { return }
        updates.dailyCheckStarted = true
        await checkUpdatesNow(daily: true)
    }

    /// «Проверить обновления»: the client, then the keyless details of the items it does not hold.
    func checkUpdatesNow(daily: Bool) async {
        guard !updates.checking else {
            if !daily { fail(Text.updatesAlreadyChecking) }
            return
        }
        updates.checking = true
        if !daily { busyCount += 1 }
        changed()
        let result: Result<UpdateCheckReport, Error>
        do {
            result = .success(try await library.checkUpdates())
        } catch {
            result = .failure(error)
        }
        updates.checking = false
        if !daily { busyCount -= 1 }
        switch result {
        case .failure(let error):
            if !daily { fail(Text.updatesCheckFailed(Text.failure(LibraryFailure(error)))) } else { changed() }
        case .success(let report):
            updates.lastCheck = report
            if report.failure == nil { updates.checkedAt = report.checkedAt }
            updates.marks = Dictionary(report.marks.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
            await reloadLibrary(report: false)
            let text = Text.updatesChecked(report)
            if daily {
                // The daily check speaks only when it found something.
                if report.updateCount > 0 || !report.gone.isEmpty { say(text) } else { changed() }
            } else if report.failure != nil {
                fail(text)
            } else {
                say(text)
            }
        }
    }

    /// «Обновить»: the client's newer copy of this wallpaper, now.
    private func applyUpdate(key: String) async {
        guard let mark = updates.marks[key] else {
            fail(Text.updateNothingToApply(title(forKey: key) ?? key))
            return
        }
        guard mark.clientHolds else {
            // The client does not hold it: he subscribes in Steam and the client fetches it.
            fail(mark.text)
            return
        }
        let id = mark.workshopID
        beginFileWork()
        busyCount += 1
        changed()
        let result = await library.run { try $0.applyClientUpdate(workshopID: id) }
        busyCount -= 1
        endFileWork()
        switch result {
        case .failure(let failure):
            fail(Text.updateFailed(DisplayText.clean(mark.title), Text.failure(failure)))
        case .success(let taken):
            _ = await steamLook(.statusOnly, quiet: true)
            await reloadLibrary(report: false)
            if taken {
                // A playlist that plays it gets it again; a display that shows it shows the new copy.
                say(Text.updateApplied(DisplayText.clean(mark.title)))
            } else {
                fail(Text.updateNotYetThere(DisplayText.clean(mark.title)))
            }
        }
    }

    /// «Сверить подписки со Steam» (his click): one look at the client's list.
    private func checkSubscriptions() async {
        guard !updates.checkingSubscriptions else { return }
        updates.checkingSubscriptions = true
        busyCount += 1
        beginFileWork()
        changed()
        let result = await library.run { try $0.checkSubscriptions() }
        endFileWork()
        busyCount -= 1
        updates.checkingSubscriptions = false
        switch result {
        case .failure(let failure):
            fail(Text.subscriptionsCheckFailed(Text.failure(failure)))
        case .success(let report):
            updates.subscriptionCheck = report
            await reloadLibrary(report: false)
            await refreshJobs()
            let text = Text.subscriptionsChecked(report)
            if report.problem != nil { fail(text) } else { say(text) }
        }
    }

    /// What «Обновления» in «Настройки → Общее» shows.
    public var updatesView: UpdatesView {
        UpdatesView(automatic: updates.automatic, checking: updates.checking, count: updates.updateCount,
                    gone: updates.marks.values.filter { $0.state == .gone }.count,
                    lastCheck: updates.checkedAt.map { Text.updatesLastCheck(Date(timeIntervalSince1970: TimeInterval($0))) } ?? Text.updatesNeverChecked,
                    checkingSubscriptions: updates.checkingSubscriptions,
                    subscriptions: updates.subscriptionCheck.map(Text.subscriptionsChecked))
    }
}

/// «Обновления» and «Сверить подписки со Steam» of «Настройки → Общее».
public struct UpdatesView: Sendable, Equatable {
    public var automatic: Bool
    public var checking: Bool
    /// Tiles marked «Обновление».
    public var count: Int
    /// Tiles marked «удалено из Мастерской, копия сохранена».
    public var gone: Int
    public var lastCheck: String
    public var checkingSubscriptions: Bool
    /// The words of the last «Сверить подписки со Steam»; nil before it.
    public var subscriptions: String?
}
