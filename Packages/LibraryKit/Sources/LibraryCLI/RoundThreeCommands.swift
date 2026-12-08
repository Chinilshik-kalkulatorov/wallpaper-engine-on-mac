import Foundation
import LibraryKit

// The commands of round 3 of 1.0.0: `explore` («Рекомендации»), `related` (presets, an author's
// files, a collection, the author block list), `updates` and `profiles` (with hot keys,
// application rules and the first-run wizard). `subscriptions check` is in ClientCommands.swift.
// Every network command goes through the Workshop catalogue (rule 6; the transport of the
// environment in tests); nothing here downloads.

extension LibraryCLI {
    static func onOff(_ text: String?, _ what: String) throws -> Bool {
        switch text {
        case "on": return true
        case "off": return false
        default: throw UsageError(message: "\(what) needs on or off")
        }
    }

    // MARK: explore

    static func explore(_ raw: [String], _ context: Context) async throws {
        let action = raw.first.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "rows"
        let rest = raw.first == action ? Array(raw.dropFirst()) : raw
        let out = context.output
        switch action {
        case "rows", "list":
            let arguments = try Arguments(rest, flags: ["--followed"])
            guard arguments.positional.isEmpty else { throw UsageError(message: "explore rows takes no arguments") }
            let store = try context.openStore()
            let rows = try store.exploreRows(now: context.environment.now(), followedOnly: arguments.has("--followed"))
            try out.emit(rows)
            for row in rows {
                var marks: [String] = []
                if row.followed { marks.append("followed") }
                if row.rating != .none { marks.append(row.rating.rawValue) }
                out.say("\(pad(row.id, 24)) \(row.title)\(marks.isEmpty ? "" : "  [\(marks.joined(separator: ", "))]")")
            }
        case "fetch":
            let arguments = try Arguments(rest, flags: ["--refresh"])
            guard arguments.positional.count == 1, let id = arguments.positional.first else { throw UsageError(message: "explore fetch needs one row id") }
            let store = try context.openStore()
            guard let row = try store.exploreRows(now: context.environment.now()).first(where: { $0.id == id }) else {
                throw LibraryError.notFound("no row with the id \(id)")
            }
            let content = try await workshopCatalog(context).exploreRow(row, blocked: try store.blockedAuthorIDs(), refresh: arguments.has("--refresh"))
            if row.isCustom, let learned = content.learnedTitle { try store.setExploreCustomTitle(row.id, learned) }
            try out.emit(content)
            out.say("\(row.title): \(content.items.count) of \(content.totalCount) shown; \(content.hiddenByBlock) of blocked authors, \(content.hiddenByRating) not Everyone; \(content.requests) requests")
            for item in content.items { out.say("  \(pad(item.workshopID, 12)) \(item.title)") }
        case "state":
            guard rest.isEmpty else { throw UsageError(message: "explore state takes no arguments") }
            let state = try context.openStore().exploreState()
            try out.emit(state)
            out.say(state.json)
        case "follow":
            guard rest.count == 2 else { throw UsageError(message: "explore follow needs a row id and on or off") }
            let state = try context.openStore().followExploreRow(rest[0], try onOff(rest[1], "explore follow"))
            try out.emit(state)
            out.say(state.json)
        case "rate":
            guard rest.count == 2, let rating = ExploreState.Rating(rawValue: rest[1]) else { throw UsageError(message: "explore rate needs a row id and like, dislike or none") }
            let state = try context.openStore().rateExploreRow(rest[0], rating)
            try out.emit(state)
            out.say(state.json)
        case "add":
            let arguments = try Arguments(rest, values: ["--sort"])
            guard arguments.positional.count == 2, let category = ExploreCustomRow.Category(rawValue: arguments.positional[0]) else {
                throw UsageError(message: "explore add needs keyword, author or collection and a value")
            }
            var sort: WorkshopSort?
            if let name = arguments.value("--sort") {
                guard let chosen = WorkshopSort(rawValue: name) else { throw UsageError(message: "\(name) is not a sort") }
                sort = chosen
            }
            let row = try context.openStore().addExploreCustomRow(category: category, value: arguments.positional[1], sort: sort)
            try out.emit(row)
            out.say("added \(row.id): \(row.category.rawValue) \(row.value)")
        case "remove":
            guard rest.count == 1 else { throw UsageError(message: "explore remove needs the id of a row of his own") }
            let state = try context.openStore().removeExploreCustomRow(rest[0])
            try out.emit(state)
            out.say("removed \(rest[0])")
        default:
            throw UsageError(message: "unknown explore action \(action)")
        }
    }

    // MARK: related

    struct PresetCountDocument: Encodable {
        var workshopID: String
        var count: Int
        var title: String
        var address: String
    }

    static func related(_ raw: [String], _ context: Context) async throws {
        guard let action = raw.first else { throw UsageError(message: "related needs an action: presets, author, collection, blocked, block or unblock") }
        let rest = Array(raw.dropFirst())
        let out = context.output
        switch action {
        case "presets":
            let arguments = try Arguments(rest, flags: ["--count"], values: ["--page"])
            guard arguments.positional.count == 1, let id = WorkshopID.fromAddressOrID(arguments.positional[0]) else {
                throw UsageError(message: "related presets needs one Workshop id")
            }
            let store = try context.openStore()
            let query = try store.presetsQuery(of: id, page: try arguments.int("--page", range: 1...WorkshopQuery.maximumPage) ?? 1)
            let catalog = workshopCatalog(context)
            if arguments.has("--count") {
                let count = try await catalog.presetCount(query)
                try out.emit(PresetCountDocument(workshopID: id, count: count, title: RelatedTexts.presetsMenuTitle(count: count), address: query.address()))
                out.say(RelatedTexts.presetsMenuTitle(count: count))
            } else {
                let page = try await catalog.browse(query)
                try out.emit(page)
                out.say("presets of \(id): page \(page.currentPage) of \(page.totalPages), \(page.totalCount) in all")
                for item in page.items { out.say("  \(pad(item.workshopID, 12)) \(item.title)") }
            }
        case "author":
            let arguments = try Arguments(rest, flags: ["--refresh"], values: ["--sort", "--page"])
            guard arguments.positional.count == 1 else { throw UsageError(message: "related author needs one public Steam id") }
            var sort = AuthorFilesSort.newest
            if let name = arguments.value("--sort") {
                guard let chosen = AuthorFilesSort(rawValue: name) else {
                    throw UsageError(message: "--sort needs one of \(AuthorFilesSort.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                sort = chosen
            }
            let store = try context.openStore()
            let files = try await workshopCatalog(context).authorFiles(steamID: arguments.positional[0], sort: sort,
                                                                       page: try arguments.int("--page", range: 1...100_000) ?? 1,
                                                                       ageGateConfirmed: try store.ageGateConfirmed(), refresh: arguments.has("--refresh"))
            try out.emit(files)
            out.say("\(RelatedTexts.authorMenuTitle(author: files.authorName, count: files.totalCount)): \(sort.title), page \(files.page) of \(files.totalPages)"
                + "\(files.sortLimited ? " (sorted over the first \(files.sortedCount ?? 0))" : ""); \(files.hiddenByAge) hidden by the age rating; \(files.requests) requests")
            for item in files.items { out.say("  \(pad(item.workshopID, 12)) \(item.title)") }
        case "collection":
            let arguments = try Arguments(rest, flags: ["--refresh"], values: ["--limit"])
            guard arguments.positional.count == 1 else { throw UsageError(message: "related collection needs one Workshop id or address") }
            let store = try context.openStore()
            let collection = try await workshopCatalog(context).collection(id: arguments.positional[0],
                                                                           limit: try arguments.int("--limit", range: 1...WorkshopCollection.maximumItems) ?? WorkshopCollection.maximumItems,
                                                                           ageGateConfirmed: try store.ageGateConfirmed(), refresh: arguments.has("--refresh"))
            try out.emit(collection)
            out.say("collection \(collection.collectionID) \(collection.title ?? ""): \(collection.items.count) shown of \(collection.childCount); "
                + "\(collection.nestedCollections.count) collections inside, \(collection.unavailable.count) unavailable, \(collection.hiddenByAge) hidden by the age rating, \(collection.notRead) not read")
            for item in collection.items { out.say("  \(pad(item.workshopID, 12)) \(item.title)") }
        case "blocked":
            guard rest.isEmpty else { throw UsageError(message: "related blocked takes no arguments") }
            let list = try context.openStore().blockedAuthors()
            try out.emit(list)
            if list.isEmpty { out.say(RelatedTexts.blockListEmpty) }
            for author in list { out.say("\(author.steamID) \(author.name)") }
        case "block":
            let arguments = try Arguments(rest, values: ["--name"])
            guard arguments.positional.count == 1 else { throw UsageError(message: "related block needs one public Steam id") }
            let author = try context.openStore().blockAuthor(steamID: arguments.positional[0], name: arguments.value("--name") ?? "")
            try out.emit(author)
            out.say("blocked \(author.steamID) \(author.name)")
        case "unblock":
            guard rest.count == 1 else { throw UsageError(message: "related unblock needs one public Steam id") }
            let was = try context.openStore().unblockAuthor(steamID: rest[0])
            try out.emit(["unblocked": was])
            out.say(was ? "unblocked \(rest[0])" : "\(rest[0]) was not blocked")
            if !was { out.raise(exitNotFound) }
        default:
            throw UsageError(message: "unknown related action \(action)")
        }
    }

    // MARK: updates

    struct AutomaticDocument: Encodable { var automatic: Bool }

    struct ApplyUpdateDocument: Encodable {
        var workshopID: String
        var events: [SteamImportEvent]
        var marks: [UpdateMark]
    }

    static func markLine(_ mark: UpdateMark) -> String {
        "\(pad(mark.workshopID, 12)) \(pad(mark.state.rawValue, 9)) \(pad(mark.source.rawValue, 6)) \(mark.title.isEmpty ? "(no title)" : mark.title)  [\(mark.text)]"
    }

    static func updates(_ raw: [String], _ context: Context) async throws {
        let action = raw.first.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "marks"
        let rest = raw.first == action ? Array(raw.dropFirst()) : raw
        let out = context.output
        switch action {
        case "marks", "list":
            guard rest.isEmpty else { throw UsageError(message: "updates marks takes no arguments") }
            let store = try context.openStore()
            let marks = try store.updateMarks(snapshot: clientWorkshop(context).snapshot())
            try out.emit(marks)
            for mark in marks { out.say(markLine(mark)) }
            out.say("\(marks.count) marked; last check: \(date(try store.lastUpdateCheck()))")
        case "check":
            let arguments = try Arguments(rest, flags: ["--no-api"])
            guard arguments.positional.isEmpty else { throw UsageError(message: "updates check takes no arguments") }
            let store = try context.openStore()
            let report = try await store.checkUpdates(client: clientWorkshop(context), catalog: arguments.has("--no-api") ? nil : workshopCatalog(context))
            try out.emit(report)
            out.say("\(report.present) Workshop items here: \(report.clientHeld) held by the Steam client, \(report.askedAPI) asked of the Workshop in \(report.requests) requests")
            if !report.baselinesSet.isEmpty { out.say("\(report.baselinesSet.count) took the Workshop's manifest as their baseline") }
            if !report.gone.isEmpty { out.say("\(report.gone.count) removed from the Workshop now (copies kept)") }
            for mark in report.marks { out.say(markLine(mark)) }
            if let failure = report.failure {
                out.say(failure)
                out.raise(exitNetwork)
            }
        case "auto":
            let store = try context.openStore()
            if let value = rest.first {
                guard rest.count == 1 else { throw UsageError(message: "updates auto takes on or off") }
                try store.setAutomaticUpdates(try onOff(value, "updates auto"))
            }
            let automatic = try store.automaticUpdates()
            try out.emit(AutomaticDocument(automatic: automatic))
            out.say("«Обновлять автоматически»: \(automatic ? "on" : "off")")
        case "apply":
            guard rest.count == 1, let id = WorkshopID.fromAddressOrID(rest[0]) else { throw UsageError(message: "updates apply needs one Workshop id") }
            let store = try context.openStore()
            var session = ClientWorkshopSession(store: store, client: clientWorkshop(context))
            let pass = try session.applyUpdate(workshopID: id)
            let events = pass.events.filter { $0.workshopID == id }
            try out.emit(ApplyUpdateDocument(workshopID: id, events: events, marks: try store.updateMarks(snapshot: pass.snapshot).filter { $0.workshopID == id }))
            for event in events { out.say("\(event.kind.rawValue): \(event.detail)") }
            if !events.contains(where: { $0.kind == .replaced || $0.kind == .imported }) { out.raise(exitPartial) }
        default:
            throw UsageError(message: "unknown updates action \(action)")
        }
    }

    // MARK: profiles

    static func profiles(_ raw: [String], _ context: Context) throws {
        let action = raw.first.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "list"
        let rest = raw.first == action ? Array(raw.dropFirst()) : raw
        let out = context.output
        switch action {
        case "list":
            guard rest.isEmpty else { throw UsageError(message: "profiles list takes no arguments") }
            let list = try context.openStore().profiles()
            try out.emit(list)
            for profile in list { out.say("\(profile.name)  [\(profile.layout.rawValue), \(profile.displays.count) displays]") }
        case "show":
            guard rest.count == 1 else { throw UsageError(message: "profiles show needs a name") }
            guard let profile = try context.openStore().profile(name: rest[0]) else { throw LibraryError.notFound("no profile named \(rest[0])") }
            try out.emit(profile)
            out.say("\(profile.name) (\(profile.layout.rawValue))")
            for display in profile.displays {
                if let key = display.wallpaper {
                    out.say("  \(display.display): \(key)\(display.presetName.map { " @\($0)" } ?? "")")
                } else if let playlist = display.playlist {
                    out.say("  \(display.display): playlist «\(playlist.name)» of \(playlist.entries.count)")
                } else {
                    out.say("  \(display.display): nothing")
                }
            }
        case "save":
            let arguments = try Arguments(rest, values: ["--layout", "--wallpaper", "--playlist-of"])
            guard arguments.positional.count == 1 else { throw UsageError(message: "profiles save needs a name") }
            var layout = WallpaperProfile.Layout.separate
            if let name = arguments.value("--layout") {
                guard let chosen = WallpaperProfile.Layout(rawValue: name) else { throw UsageError(message: "--layout needs separate, clone or span") }
                layout = chosen
            }
            let store = try context.openStore()
            var displays: [WallpaperProfile.Display] = []
            for text in arguments.all("--wallpaper") {
                guard let equals = text.firstIndex(of: "=") else { throw UsageError(message: "--wallpaper needs <display>=<item key>[@<preset>]") }
                let display = String(text[..<equals])
                var key = String(text[text.index(after: equals)...])
                var preset: String?
                if let at = key.firstIndex(of: "@") {
                    preset = String(key[key.index(after: at)...])
                    key = String(key[..<at])
                }
                displays.append(WallpaperProfile.Display(display: display, wallpaper: key, presetName: preset))
            }
            for display in arguments.all("--playlist-of") {
                guard let entry = try store.profileDisplay(fromDisplayPlaylist: display) else { throw LibraryError.notFound("the display \(display) has no playlist with entries") }
                displays.append(entry)
            }
            let saved = try store.saveProfile(name: arguments.positional[0], layout: layout, displays: displays)
            try out.emit(saved.profile)
            out.say("\(saved.replaced ? "replaced" : "saved") the profile \(saved.profile.name)")
        case "load":
            guard rest.count == 1 else { throw UsageError(message: "profiles load needs a name") }
            let load = try context.openStore().loadProfile(name: rest[0])
            try out.emit(load)
            out.say("loaded \(load.profile.name): layout \(load.profile.layout.rawValue), \(load.strips.count) display playlists written")
            if !load.missingKeys.isEmpty {
                out.say("not in the library: \(load.missingKeys.joined(separator: ", "))")
                out.raise(exitPartial)
            }
        case "delete":
            guard rest.count == 1 else { throw UsageError(message: "profiles delete needs a name") }
            try context.openStore().deleteProfile(name: rest[0])
            try out.emit(["deleted": rest[0]])
            out.say("deleted the profile \(rest[0])")
        case "rename":
            guard rest.count == 2 else { throw UsageError(message: "profiles rename needs the old and the new name") }
            try context.openStore().renameProfile(from: rest[0], to: rest[1])
            try out.emit(["renamed": rest[1]])
            out.say("renamed \(rest[0]) to \(rest[1])")
        case "hotkeys": try hotkeys(rest, context)
        case "apprules": try appRules(rest, context)
        case "wizard":
            let store = try context.openStore()
            let sub = rest.first ?? "show"
            switch sub {
            case "show":
                guard rest.count <= 1 else { throw UsageError(message: "profiles wizard show takes no arguments") }
            case "set":
                guard rest.count == 2 else { throw UsageError(message: "profiles wizard set needs on or off") }
                try store.setWizardShown(try onOff(rest[1], "profiles wizard set"))
            default:
                throw UsageError(message: "unknown profiles wizard action \(sub)")
            }
            let shown = try store.wizardShown()
            try out.emit(["shown": shown])
            out.say("the first-run wizard was \(shown ? "shown" : "not shown yet")")
        default:
            throw UsageError(message: "unknown profiles action \(action)")
        }
    }

    static func hotkeys(_ raw: [String], _ context: Context) throws {
        let action = raw.first.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "list"
        let rest = raw.first == action ? Array(raw.dropFirst()) : raw
        let out = context.output
        let store = try context.openStore()
        switch action {
        case "list":
            guard rest.isEmpty else { throw UsageError(message: "profiles hotkeys list takes no arguments") }
        case "set", "remove":
            let arguments = try Arguments(rest, values: ["--action", "--key", "--mod", "--value", "--location", "--title"])
            guard arguments.positional.isEmpty, let name = arguments.value("--action"), let hotkeyAction = Hotkey.Action(rawValue: name) else {
                throw UsageError(message: "--action needs one of \(Hotkey.Action.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            if action == "set" {
                guard let code = try arguments.int("--key", range: 0...127) else { throw UsageError(message: "--key needs a macOS key code from 0 to 127") }
                var modifiers: [Hotkey.Modifier] = []
                for text in arguments.all("--mod") {
                    guard let modifier = Hotkey.Modifier(rawValue: text) else { throw UsageError(message: "--mod needs control, option, shift or command") }
                    modifiers.append(modifier)
                }
                let change = try store.setHotkey(Hotkey(action: hotkeyAction, keyCode: code, modifiers: modifiers, value: arguments.value("--value"),
                                                        location: arguments.value("--location"), title: arguments.value("--title")))
                for displaced in change.displaced { out.say("removed the same keys from \(displaced.action.rawValue)") }
            } else {
                let removed = try store.removeHotkey(action: hotkeyAction, value: arguments.value("--value"), location: arguments.value("--location"))
                if removed == 0 { out.raise(exitNotFound) }
            }
        default:
            throw UsageError(message: "unknown profiles hotkeys action \(action)")
        }
        let list = try store.hotkeys()
        try out.emit(list)
        for key in list { out.say("\(pad(key.combination, 12)) \(key.action.title)\(key.value.map { " \($0)" } ?? "")\(key.location.map { " on \($0)" } ?? "")") }
    }

    static func appRules(_ raw: [String], _ context: Context) throws {
        let action = raw.first.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "list"
        let rest = raw.first == action ? Array(raw.dropFirst()) : raw
        let out = context.output
        let store = try context.openStore()
        switch action {
        case "list":
            guard rest.isEmpty else { throw UsageError(message: "profiles apprules list takes no arguments") }
        case "add":
            let arguments = try Arguments(rest, values: ["--app", "--name", "--condition", "--action", "--target"])
            guard arguments.positional.isEmpty, let app = arguments.value("--app") else { throw UsageError(message: "profiles apprules add needs --app") }
            let condition = try arguments.value("--condition").map { text -> AppRule.Condition in
                guard let value = AppRule.Condition(rawValue: text) else { throw UsageError(message: "--condition needs one of \(AppRule.Condition.allCases.map(\.rawValue).joined(separator: ", "))") }
                return value
            } ?? .running
            let ruleAction = try arguments.value("--action").map { text -> AppRule.Action in
                guard let value = AppRule.Action(rawValue: text) else { throw UsageError(message: "--action needs one of \(AppRule.Action.allCases.map(\.rawValue).joined(separator: ", "))") }
                return value
            } ?? .pause
            try store.addAppRule(AppRule(app: app, name: arguments.value("--name") ?? app, condition: condition, action: ruleAction, target: arguments.value("--target")))
        case "remove":
            guard rest.count == 1, let index = Int(rest[0]) else { throw UsageError(message: "profiles apprules remove needs an index from 0") }
            try store.removeAppRule(at: index)
        case "move":
            guard rest.count == 2, let from = Int(rest[0]), let to = Int(rest[1]) else { throw UsageError(message: "profiles apprules move needs two indexes from 0") }
            try store.moveAppRule(from: from, to: to)
        default:
            throw UsageError(message: "unknown profiles apprules action \(action)")
        }
        let rules = try store.appRules()
        try out.emit(rules)
        for (index, rule) in rules.enumerated() {
            out.say("\(index) \(rule.name) (\(rule.app)): \(rule.condition.title) → \(rule.action.title)\(rule.target.map { " \($0)" } ?? "")")
        }
    }
}
