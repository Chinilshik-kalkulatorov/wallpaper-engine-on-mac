import CoreGraphics
import Foundation
import ImageIO
import LibraryKit
import Testing
@testable import DriftglassCore

// The pure parts of the tab «Мастерская» and of the previews: what an address is, the allow-list
// and the rule list made from it, the bar of an item page, what is counted as stopped, and the
// bounds of what is decoded of an animated preview. The model is driven with a stub in place of
// the Web API; nothing here reaches the network or opens a web view.

@Suite struct WorkshopAddressTests {
    let site = WorkshopSite()

    private func kind(_ text: String) -> WorkshopAddress {
        guard let url = URL(string: text) else { return .outside(.otherPage) }
        return site.classify(url)
    }

    @Test func thePagesOfTheWorkshopOfWallpaperEngineAreShown() {
        #expect(site.home.absoluteString == "https://steamcommunity.com/app/431960/workshop/")
        #expect(kind(site.home.absoluteString) == .home)
        #expect(kind("https://steamcommunity.com/app/431960/workshop") == .home)
        #expect(kind("https://STEAMCOMMUNITY.com/App/431960/Workshop/") == .home)
        #expect(kind("https://steamcommunity.com/workshop/browse/?appid=431960&browsesort=trend&section=readytouseitems&days=7") == .browse)
        #expect(kind("https://steamcommunity.com/workshop/browse/?appid=431960&searchtext=%D0%BC%D0%BE%D1%80%D0%B5&p=3") == .browse)
        #expect(kind("https://steamcommunity.com/id/someone/myworkshopfiles/?appid=431960") == .browse)
        #expect(kind("https://steamcommunity.com/profiles/76561190000000000/myworkshopfiles/?appid=431960&p=2") == .browse)
        #expect(kind("https://steamcommunity.com/sharedfiles/filedetails/?id=3828403978") == .item(id: "3828403978"))
        #expect(kind("https://steamcommunity.com/sharedfiles/filedetails/?id=3828403978&searchtext=") == .item(id: "3828403978"))
        #expect(kind("https://steamcommunity.com/workshop/filedetails/?id=42") == .item(id: "42"))
        #expect(site.itemAddress("42").absoluteString == "https://steamcommunity.com/sharedfiles/filedetails/?id=42")
        #expect(kind(site.itemAddress("42").absoluteString).itemID == "42")
        #expect(WorkshopAddress.home.isAllowed && WorkshopAddress.browse.isAllowed && WorkshopAddress.item(id: "1").isAllowed)
    }

    @Test func nothingThatSignsInIsAPage() {
        let signIn = [
            "https://steamcommunity.com/login/home/?goto=sharedfiles%2Ffiledetails%2F%3Fid%3D3828403978",
            "https://steamcommunity.com/login", "https://steamcommunity.com/Login/", "https://steamcommunity.com/openid/login?x=1",
            "https://steamcommunity.com/oauth/login", "https://steamcommunity.com/mobilelogin", "https://steamcommunity.com/my/myworkshopfiles/?appid=431960",
            "https://login.steampowered.com/", "https://login.steampowered.com/jwt/refresh", "https://store.steampowered.com/login/?redir=x",
            "https://store.steampowered.com/join/", "https://help.steampowered.com/login/", "https://checkout.steampowered.com/checkout/",
            "https://partner.steamgames.com/login", "http://steamcommunity.com/login/home/",
        ]
        for address in signIn {
            #expect(kind(address) == .signIn, "\(address)")
            #expect(!kind(address).isAllowed)
            if let url = URL(string: address) { #expect(!site.allowsResource(url), "\(address)") }
        }
        // A word that only begins like a sign-in path is no sign-in path.
        #expect(kind("https://steamcommunity.com/loginfo") == .outside(.otherPage))
        #expect(kind("https://steamcommunity.com/app/431960/workshop/?login=1") == .home)
    }

    @Test func steamLinksAndEverythingElseStayOutside() {
        #expect(kind("steam://url/CommunityFilePage/3828403978") == .steamLink)
        #expect(kind("STEAM://open/console") == .steamLink)
        #expect(!WorkshopAddress.steamLink.isAllowed)
        #expect(kind("http://steamcommunity.com/app/431960/workshop/") == .outside(.notSecure))
        #expect(kind("https://store.steampowered.com/app/431960/Wallpaper_Engine/") == .outside(.otherHost("store.steampowered.com")))
        #expect(kind("https://www.youtube.com/watch?v=x") == .outside(.otherHost("www.youtube.com")))
        // A host that only ends like the page host, or only begins like it.
        #expect(kind("https://evilsteamcommunity.com/app/431960/workshop/") == .outside(.otherHost("evilsteamcommunity.com")))
        #expect(kind("https://steamcommunity.com.example.org/app/431960/workshop/") == .outside(.otherHost("steamcommunity.com.example.org")))
        #expect(kind("https://www.steamcommunity.com/app/431960/workshop/") == .outside(.otherHost("www.steamcommunity.com")))
        #expect(kind("https://user:secret@steamcommunity.com/app/431960/workshop/") == .outside(.otherPage))
        #expect(kind("https://steamcommunity.com:8443/app/431960/workshop/") == .outside(.otherPage))
        #expect(kind("mailto:someone@example.org") == .outside(.otherScheme("mailto")))
        #expect(kind("javascript:void(0)") == .outside(.otherScheme("javascript")))
        #expect(kind("file:///etc/hosts") == .outside(.otherScheme("file")))
        // Other pages of the community, and the Workshop of another application.
        #expect(kind("https://steamcommunity.com/") == .outside(.otherPage))
        #expect(kind("https://steamcommunity.com/app/431960/discussions/") == .outside(.otherPage))
        #expect(kind("https://steamcommunity.com/id/someone/") == .outside(.otherPage))
        #expect(kind("https://steamcommunity.com/linkfilter/?u=https%3A%2F%2Fexample.org") == .outside(.otherPage))
        #expect(kind("https://steamcommunity.com/sharedfiles/filedetails/changelog/42") == .outside(.otherPage))
        #expect(kind("https://steamcommunity.com/sharedfiles/filedetails/?id=abc") == .outside(.otherPage))
        #expect(kind("https://steamcommunity.com/sharedfiles/filedetails/") == .outside(.otherPage))
        #expect(kind("https://steamcommunity.com/app/4000/workshop/") == .outside(.otherApplication))
        #expect(kind("https://steamcommunity.com/workshop/browse/?appid=4000") == .outside(.otherApplication))
        #expect(kind("https://steamcommunity.com/workshop/browse/") == .outside(.otherApplication))
        #expect(kind("https://steamcommunity.com/id/someone/myworkshopfiles/") == .outside(.otherApplication))
    }

    @Test func aStubSiteBehindAnotherSchemeFollowsTheSameRules() {
        let stub = WorkshopSite(scheme: "DGWS")
        #expect(stub.scheme == "dgws" && stub.home.absoluteString == "dgws://steamcommunity.com/app/431960/workshop/")
        func kind(_ text: String) -> WorkshopAddress { URL(string: text).map { stub.classify($0) } ?? .outside(.otherPage) }
        #expect(kind("dgws://steamcommunity.com/sharedfiles/filedetails/?id=9101") == .item(id: "9101"))
        #expect(kind("dgws://steamcommunity.com/login/home/") == .signIn)
        #expect(kind("dgws://store.steampowered.com/app/431960/") == .outside(.otherHost("store.steampowered.com")))
        #expect(kind("steam://url/CommunityFilePage/9101") == .steamLink)
        // The real scheme is another scheme for the stub: the self-test cannot end up on the network.
        #expect(kind("https://steamcommunity.com/app/431960/workshop/") == .outside(.otherScheme("https")))
    }
}

@Suite struct WorkshopAllowListTests {
    let site = WorkshopSite()

    private func allows(_ text: String) -> Bool { URL(string: text).map { site.allowsResource($0) } ?? false }

    @Test func aPageLoadsOnlyFromTheHostsOnTheList() {
        // What the pages were seen to load from on 2026-11-18.
        for host in ["steamcommunity.com", "cdn.fastly.steamstatic.com", "community.fastly.steamstatic.com", "shared.fastly.steamstatic.com",
                     "store.fastly.steamstatic.com", "avatars.fastly.steamstatic.com", "video.fastly.steamstatic.com", "clan.fastly.steamstatic.com",
                     "store.steamstatic.com", "community.akamai.steamstatic.com", "images.steamusercontent.com"] {
            #expect(allows("https://\(host)/public/css/site.css"), "\(host)")
        }
        for address in ["https://store.steampowered.com/dynamicstore/userdata/", "https://api.steampowered.com/ISteamUser/x", "https://www.youtube.com/embed/x",
                        "https://i.imgur.com/x.png", "https://www.google-analytics.com/collect", "https://steamstatic.com/x.css",
                        "https://evilsteamstatic.com/x.css", "https://steamstatic.com.example.org/x.css", "https://images.steamusercontent.com.example.org/x.png",
                        "https://sub.images.steamusercontent.com/x.png", "http://cdn.fastly.steamstatic.com/x.css", "wss://steamcommunity.com/socket",
                        "https://steamcommunity.com:444/x", "https://a:b@steamcommunity.com/x", "https://steamcommunity.com/login/getrsakey/",
                        "https://steamcommunity.com/openid/x", "ftp://steamcommunity.com/x"] {
            #expect(!allows(address), "\(address)")
        }
        #expect(WorkshopSite.HostRule.below("steamstatic.com").matches("a.b.steamstatic.com"))
        #expect(!WorkshopSite.HostRule.below("steamstatic.com").matches("steamstatic.com"))
        #expect(!WorkshopSite.HostRule.exact("steamcommunity.com").matches("x.steamcommunity.com"))
        // The list is small and in one place.
        #expect(WorkshopSite.resourceHosts.count == 3)
    }

    private func filters(_ site: WorkshopSite, action: String) -> [String] {
        site.contentRules.compactMap { rule in
            guard (rule["action"] as? [String: String])?["type"] == action else { return nil }
            return (rule["trigger"] as? [String: String])?["url-filter"]
        }
    }

    @Test func theRuleListIsMadeFromTheSameLists() throws {
        let rules = site.contentRules
        // Everything that goes to a network is blocked first; what follows lets the list through.
        #expect((rules[0]["trigger"] as? [String: String])?["url-filter"] == "^https?://")
        #expect((rules[1]["trigger"] as? [String: String])?["url-filter"] == "^wss?://")
        #expect((rules[0]["action"] as? [String: String])?["type"] == "block")
        #expect(filters(site, action: "ignore-previous-rules") == [
            "^https://steamcommunity\\.com/", "^https://([a-z0-9-]+\\.)+steamstatic\\.com/", "^https://images\\.steamusercontent\\.com/",
        ])
        // The sign-in paths of the page host are blocked again, after the rules that let it through.
        let blocked = filters(site, action: "block")
        for path in WorkshopSite.signInPaths {
            #expect(blocked.contains("^https://steamcommunity\\.com/\(path)[/?#]"))
            #expect(blocked.contains("^https://steamcommunity\\.com/\(path)$"))
        }
        let lastAllow = try #require(rules.lastIndex { ($0["action"] as? [String: String])?["type"] == "ignore-previous-rules" })
        let firstSignIn = try #require(rules.firstIndex { (($0["trigger"] as? [String: String])?["url-filter"] ?? "").contains("/login") })
        #expect(firstSignIn > lastAllow)
        // A filter of a rule list has no alternatives; every rule has exactly a trigger and an action.
        for rule in rules {
            #expect(rule.count == 2)
            let filter = (rule["trigger"] as? [String: String])?["url-filter"]
            let hasAlternatives = filter?.contains(Character("|")) ?? true
            #expect(!hasAlternatives, "\(filter ?? "no filter")")
        }
        // The text WebKit is given is that list as JSON.
        let parsed = try JSONSerialization.jsonObject(with: Data(site.contentRulesJSON.utf8)) as? [[String: [String: String]]]
        #expect(parsed?.count == rules.count)
        #expect(site.contentRulesIdentifier.hasPrefix("driftglass-workshop-"))
        #expect(site.contentRulesIdentifier == WorkshopSite().contentRulesIdentifier)
    }

    @Test func theRulesOfAStubSiteBlockItsOwnSchemeToo() {
        let stub = WorkshopSite(scheme: "dgws")
        #expect(filters(stub, action: "block").prefix(3) == ["^https?://", "^wss?://", "^dgws://"])
        #expect(filters(stub, action: "ignore-previous-rules").first == "^dgws://steamcommunity\\.com/")
        // Nothing of the real network is let through for a stub.
        #expect(!filters(stub, action: "ignore-previous-rules").contains { $0.contains("https") })
        #expect(stub.contentRulesIdentifier != WorkshopSite().contentRulesIdentifier)
    }
}

@Suite struct WorkshopBarTests {
    private func list(_ name: String, kind: String = "custom", items: Int = 1, present: Int = 0) -> WantedSummary.ListInfo {
        WantedSummary.ListInfo(name: name, kind: kind, itemCount: items, presentCount: present)
    }

    @Test func aWallpaperThatIsNowhereCanBeAddedAndItsCommandCopied() {
        let facts = WorkshopFacts(id: "42", kind: .wallpaper, title: "Маяк", itemKind: "scene", sizeBytes: 5 << 20)
        let bar = WorkshopBar(id: "42", subject: .known(facts), presence: WorkshopPresence())
        #expect(bar.showsAdd && bar.canAdd && bar.addDisabledReason == nil && bar.canCopyCommand)
        #expect(!bar.showsCollection && !bar.canImportCollection && !bar.isCollection)
        #expect(bar.command == "workshop_download_item 431960 42")
        #expect(bar.status == "Обои «Маяк» (сцена, \(Text.bytes(5 << 20))): нет ни в библиотеке, ни в списке загрузки.")
    }

    @Test func theBarSaysWhereTheWallpaperStands() {
        let facts = WorkshopFacts(id: "42", kind: .wallpaper, title: "Маяк")
        var presence = WorkshopPresence()
        presence.known = true
        var bar = WorkshopBar(id: "42", subject: .known(facts), presence: presence)
        // A tile without files that is on no list (its copy was deleted): it can be listed again.
        #expect(bar.canAdd && bar.status == "Обои «Маяк»: есть в сетке без файлов, в списке загрузки нет.")
        // On the list of subscriptions: said, and it may still be put on the list of the tab.
        bar.presence.lists = [list("subscriptions", kind: "subscriptions")]
        #expect(bar.canAdd && bar.status == "Обои «Маяк»: в списке загрузки (подписки), ещё не загружены.")
        // On the list of the tab: the button has nothing left to do and says why.
        bar.presence.lists.append(list(WorkshopBar.listName))
        #expect(!bar.canAdd && bar.addDisabledReason == Text.workshopAddAlreadyListed && bar.canCopyCommand)
        #expect(bar.status == "Обои «Маяк»: в списке загрузки (подписки, из Мастерской), ещё не загружены.")
        bar.presence.downloaded = true
        #expect(!bar.canAdd && bar.addDisabledReason == Text.workshopAddAlreadyDownloaded)
        #expect(bar.status == "Обои «Маяк»: уже в библиотеке.")
    }

    @Test func aCollectionOffersItsWholeListAndNothingElse() {
        let facts = WorkshopFacts(id: "910", kind: .collection, title: "Подборка")
        var bar = WorkshopBar(id: "910", subject: .known(facts), presence: WorkshopPresence())
        #expect(bar.isCollection && bar.showsCollection && bar.canImportCollection)
        #expect(!bar.showsAdd && !bar.canAdd && !bar.canCopyCommand && bar.addDisabledReason == Text.workshopBarIsCollection)
        #expect(bar.status == "Коллекция «Подборка»: её обои можно добавить в список загрузки целиком.")
        bar.presence.collectionList = list("collection-910", kind: "collection", items: 12, present: 3)
        #expect(bar.status == "Коллекция «Подборка»: уже загружена списком, обоев 12, из них в библиотеке 3.")
    }

    @Test func whatIsNotAWallpaperOrNotKnownYet() {
        var bar = WorkshopBar(id: "7", subject: .checking, presence: WorkshopPresence())
        #expect(!bar.canAdd && !bar.canCopyCommand && !bar.canImportCollection && bar.addDisabledReason == Text.workshopBarChecking)
        #expect(bar.status.hasPrefix("Файл Мастерской 7: узнаю в Мастерской"))
        bar.subject = .known(WorkshopFacts(id: "7", kind: .otherApplication, title: "Чужое"))
        #expect(!bar.canAdd && !bar.canCopyCommand && !bar.canImportCollection && bar.status == Text.workshopBarOtherApplication)
        // Hidden or for friends only: the Web API says nothing, the Steam client of the owner may still get it.
        bar.subject = .known(WorkshopFacts(id: "7", kind: .unavailable))
        #expect(bar.canAdd && bar.canCopyCommand && !bar.showsCollection)
        #expect(bar.status.contains("Web API Steam сведений о нём не отдаёт"))
        // No answer at all: it may be a wallpaper or a collection, and both are offered.
        bar.subject = .unknown("нет связи с Web API Steam")
        #expect(bar.canAdd && bar.canCopyCommand && bar.showsCollection && bar.canImportCollection)
        #expect(bar.status == "Файл Мастерской 7: сведения получить не удалось (нет связи с Web API Steam). Сейчас: нет ни в библиотеке, ни в списке загрузки.")
    }

    @Test func whatWasStoppedIsCountedWithinBounds() {
        var log = WorkshopBlockLog()
        #expect(log.total == 0 && Text.workshopBlockedLine(log).hasPrefix("Остановлено: ничего."))
        log.note(.signIn, host: "steamcommunity.com")
        log.note(.outsidePage, host: "Store.SteamPowered.com")
        log.note(.outsidePage, host: "store.steampowered.com")
        log.note(.steamLink, host: "steam://")
        log.note(.frame, host: "www.youtube.com")
        log.note(.download, host: nil)
        #expect(log.total == 6 && log.counts[.outsidePage] == 2 && log.hosts["store.steampowered.com"] == 2)
        #expect(log.hostList.first?.host == "store.steampowered.com")
        let line = Text.workshopBlockedLine(log)
        #expect(line.hasPrefix("Остановлено: переходов ко входу в Steam: 1, ссылок steam://: 1, переходов за пределы Мастерской: 2, вложенных страниц: 1, загрузок файлов: 1 (store.steampowered.com 2, "))
        #expect(line.contains("images.steamusercontent.com") && line.contains("их оно не считает"))
        // A page cannot make the list of hosts grow without end.
        for index in 0..<500 { log.note(.frame, host: "host-\(index).example.org") }
        #expect(log.hosts.count == WorkshopBlockLog.hostLimit + 1 && log.total == 506)
        #expect((log.hosts[WorkshopBlockLog.otherHosts] ?? 0) > 400)
    }

    @Test func theNotesAreRussianAndSayWhatToDoInstead() {
        #expect(Text.workshopNoSignIn.contains("Вход в Steam здесь не предлагается") && Text.workshopNoSignIn.contains("«Подписаться»"))
        #expect(Text.workshopNoSteamLinks.contains("steam://"))
        #expect(Text.workshopOutside(.otherHost("store.steampowered.com")).contains("store.steampowered.com"))
        #expect(Text.workshopBarNote.contains("сам ничего не скачивает"))
        #expect(Text.wantedListName(WorkshopBar.listName, kind: "custom") == "из Мастерской")
    }
}

@Suite @MainActor struct WorkshopModelTests {
    static func catalogue(_ host: @escaping @Sendable () -> String) -> @Sendable (WebStub.Request) -> WebStub.Reply {
        { request in
            if request.method == "GET" { return WebStub.Reply(body: WebStub.png) }
            if request.path.contains("GetCollectionDetails") {
                return WebStub.collectionReply(id: request.ids.first ?? "", children: ["9101", "9102"])
            }
            return WebStub.detailsReply(request.ids.map { id -> [String: Any] in
                switch id {
                case "9101": return WebStub.details(id: id, title: "Маяк", size: 5 << 20, tags: ["Scene"], previewHost: host())
                case "9102": return WebStub.details(id: id, title: "Дождь", size: 1 << 20, tags: ["Video"], previewHost: host())
                case "910":
                    var entry = WebStub.details(id: id, title: "Подборка", size: 0, tags: [])
                    entry["creator_app_id"] = 766
                    return entry
                case "777":
                    var entry = WebStub.details(id: id, title: "Чужое", size: 100, tags: [])
                    entry["creator_app_id"] = 4000
                    entry["consumer_app_id"] = 4000
                    return entry
                default: return ["publishedfileid": id, "result": 9]
                }
            })
        }
    }

    private func makeFixture(items: Bool = false) throws -> (ModelFixture, WebStub) {
        let box = LibraryServiceWantedTests.HostBox()
        let web = WebStub(handler: Self.catalogue { box.host })
        box.host = web.host
        return (try ModelFixture(items: items, web: web), web)
    }

    private func item(_ id: String) -> String { "https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)" }

    @Test func anItemPageGetsABarAndGoesOntoTheListOfTheTab() async throws {
        let (fixture, web) = try makeFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.start(startAgent: false)
        #expect(model.workshopPage == nil)

        // A listing has no bar, and the Web API is asked nothing about it.
        await model.execute(.workshopVisited(address: "https://steamcommunity.com/app/431960/workshop/", title: "Steam Workshop"))
        #expect(model.workshopPage == WorkshopPage(address: "https://steamcommunity.com/app/431960/workshop/", title: "Steam Workshop", kind: .home))
        await model.execute(.workshopAdd)
        #expect(model.message?.isError == true && model.message?.text == Text.workshopNothingToAdd)
        await model.execute(.workshopCopyCommand)
        #expect(fixture.recorder.copied.isEmpty && web.requests.isEmpty)

        // The page of a wallpaper: one question with nothing but the id.
        await model.execute(.workshopVisited(address: item("9101"), title: "Steam Workshop::Маяк"))
        var bar = try #require(model.workshopPage?.bar)
        #expect(model.workshopPage?.kind == .item(id: "9101") && model.workshopPage?.title == "Steam Workshop::Маяк")
        #expect(bar.subject == .known(WorkshopFacts(id: "9101", kind: .wallpaper, title: "Маяк", itemKind: "scene", sizeBytes: 5 << 20)))
        #expect(bar.presence == WorkshopPresence() && bar.canAdd && bar.canCopyCommand && !bar.showsCollection)
        #expect(web.requests.count == 1 && web.requests.first?.path.contains("GetPublishedFileDetails") == true && web.requests.first?.ids == ["9101"])
        // Nothing went into the library for a page that was only looked at.
        #expect(model.items.isEmpty && model.wanted.lists.isEmpty)
        // The title arriving later is taken; the same page asks nothing again.
        await model.execute(.workshopVisited(address: item("9101"), title: "Маяк"))
        #expect(model.workshopPage?.title == "Маяк" && web.requests.count == 1)

        await model.execute(.workshopCopyCommand)
        #expect(fixture.recorder.copied == ["workshop_download_item 431960 9101\n"])
        #expect(model.message?.text == Text.workshopCommandCopied("9101") && model.message?.isError == false)

        // «В список загрузки»: the wanted list `browser`, then title, size and picture as for every list.
        await model.execute(.workshopAdd)
        #expect(model.wanted.lists.map(\.name) == [WorkshopBar.listName] && model.wanted.lists.first?.itemCount == 1)
        let tile = try #require(fixture.entry("9101"))
        #expect(tile.title == "Маяк" && !tile.isPresent && tile.kind == .scene && tile.sizeBytes == 5 << 20)
        #expect(tile.previewPath?.hasSuffix("/library/cache/previews/9101.png") == true)
        #expect(tile.downloadCommand == "workshop_download_item 431960 9101")
        #expect(model.message?.isError == false)
        #expect(model.message?.text == Text.workshopAdded("Маяк", id: "9101") + " "
            + Text.metadataDone(asked: 1, answered: 1, notPublic: 0, unanswered: 0) + " " + Text.previewsDone(fetched: 1, failed: 0, wanted: 1))
        #expect(!model.isBusy && model.progress == nil)
        // Nothing was downloaded and nothing was opened.
        #expect(fixture.recorder.opened.isEmpty && fixture.agent.actions.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.folder("9101")))

        bar = try #require(model.workshopPage?.bar)
        #expect(bar.presence.known && !bar.presence.downloaded && bar.presence.lists.map(\.name) == [WorkshopBar.listName])
        #expect(!bar.canAdd && bar.addDisabledReason == Text.workshopAddAlreadyListed && bar.canCopyCommand)
        #expect(bar.status == "Обои «Маяк» (сцена, \(Text.bytes(5 << 20))): в списке загрузки (из Мастерской), ещё не загружены.")
        await model.execute(.workshopAdd)
        #expect(model.message?.isError == true && model.message?.text == Text.workshopAddRefused(Text.workshopAddAlreadyListed))
        #expect(model.wanted.lists.first?.itemCount == 1)
    }

    @Test func aCollectionPageLoadsTheCollection() async throws {
        let (fixture, _) = try makeFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.start(startAgent: false)
        await model.execute(.workshopVisited(address: item("910"), title: "Steam Workshop::Подборка"))
        var bar = try #require(model.workshopPage?.bar)
        #expect(bar.isCollection && bar.canImportCollection && !bar.showsAdd && !bar.canCopyCommand)
        // A collection is no wallpaper: it is not put on the list as one, and it has no command.
        await model.execute(.workshopAdd)
        #expect(model.message?.isError == true && model.message?.text == Text.workshopAddRefused(Text.workshopBarIsCollection))
        await model.execute(.workshopCopyCommand)
        #expect(fixture.recorder.copied.isEmpty && model.wanted.lists.isEmpty)

        await model.execute(.workshopImportCollection)
        #expect(model.wanted.lists.map(\.name) == ["collection-910"] && model.items.map(\.id).sorted() == ["9101", "9102"])
        #expect(model.message?.text.hasPrefix(Text.wantedImported(list: "коллекция 910", total: 2, added: 2, present: 0)) == true)
        #expect(model.message?.isError == false)
        bar = try #require(model.workshopPage?.bar)
        #expect(bar.presence.collectionList?.itemCount == 2)
        #expect(bar.status == "Коллекция «Подборка»: уже загружена списком, обоев 2, из них в библиотеке 0.")
    }

    @Test func aFileOfAnotherApplicationAndAHiddenOne() async throws {
        let (fixture, _) = try makeFixture(items: true)
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.start(startAgent: false)
        await model.execute(.workshopVisited(address: item("777"), title: ""))
        #expect(model.workshopPage?.bar?.facts?.kind == .otherApplication && model.workshopPage?.bar?.canAdd == false)
        await model.execute(.workshopAdd)
        #expect(model.message?.text == Text.workshopAddRefused(Text.workshopBarOtherApplication) && model.wanted.lists.isEmpty)

        // A wallpaper that is in the library already (the Web API of the test does not know it).
        await model.execute(.workshopVisited(address: item("100"), title: ""))
        let bar = try #require(model.workshopPage?.bar)
        #expect(bar.facts?.kind == .unavailable && bar.presence.downloaded && bar.presence.title == "Океан")
        #expect(!bar.canAdd && bar.addDisabledReason == Text.workshopAddAlreadyDownloaded && bar.status.contains("уже в библиотеке"))

        // An address that is no item page takes the bar away.
        await model.execute(.workshopVisited(address: "https://steamcommunity.com/workshop/browse/?appid=431960", title: ""))
        #expect(model.workshopPage?.kind == .browse && model.workshopPage?.bar == nil)
        await model.execute(.workshopVisited(address: "https://steamcommunity.com/login/home/", title: ""))
        #expect(model.workshopPage?.kind == .signIn && model.workshopPage?.bar == nil)
    }

    @Test func withoutANetworkTheBarSaysSoAndTheIdStillGoesOntoTheList() async throws {
        let (fixture, web) = try makeFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        await model.start(startAgent: false)
        web.offline = true
        await model.execute(.workshopVisited(address: item("9102"), title: ""))
        var bar = try #require(model.workshopPage?.bar)
        #expect(bar.subject == .unknown("нет связи с Web API Steam") && bar.canAdd && bar.canCopyCommand && bar.showsCollection)
        await model.execute(.workshopAdd)
        #expect(model.wanted.lists.map(\.name) == [WorkshopBar.listName] && fixture.entry("9102")?.isPresent == false)
        #expect(model.message?.isError == true && model.message?.text.hasPrefix(Text.workshopAdded(nil, id: "9102")) == true)
        #expect(model.message?.text.contains("Нет связи с Мастерской Steam") == true)
        // The network is back: the same page learns what it is when it is opened again.
        web.offline = false
        await model.execute(.workshopVisited(address: "https://steamcommunity.com/app/431960/workshop/", title: ""))
        await model.execute(.workshopVisited(address: item("9102"), title: ""))
        bar = try #require(model.workshopPage?.bar)
        #expect(bar.facts?.title == "Дождь" && bar.presence.lists.map(\.name) == [WorkshopBar.listName] && !bar.canAdd)
    }
}

/// Writes a GIF of `frames` frames that differ from each other.
func writeTestGIF(to url: URL, frames: Int, width: Int, height: Int, delay: Double) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, frames, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    for index in 0..<frames {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        context.setFillColor(red: CGFloat(index) / CGFloat(max(1, frames)), green: 0.3, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: (index * 7) % max(1, width - 8), y: height / 3, width: 8, height: 8))
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
    }
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

@Suite struct PreviewBoundsTests {
    @Test func aPlanKeepsAnAnimationWithinItsBudget() throws {
        var limits = AnimationLimits()
        #expect(limits.maxPixelSize == 380 && limits.byteBudget == 16 << 20 && limits.maxFrames == 120)
        // A small animation is taken whole.
        var plan = try #require(AnimationPlan.make(sourceFrames: 24, sourceWidth: 300, sourceHeight: 200, limits: limits))
        #expect(plan == AnimationPlan(width: 300, height: 200, bytesPerFrame: 240_000, step: 1, frameCount: 24))
        #expect(plan.sourceIndexes(of: 24) == Array(0..<24))
        // A large one is scaled to the tile and thinned out: 600 frames of 1920 x 1080.
        plan = try #require(AnimationPlan.make(sourceFrames: 600, sourceWidth: 1920, sourceHeight: 1080, limits: limits))
        #expect(plan.width == 380 && plan.height == 214 && plan.bytesPerFrame == 380 * 214 * 4)
        #expect(plan.totalBytes <= limits.byteBudget && plan.frameCount <= limits.maxFrames)
        #expect(plan.step == 12 && plan.frameCount == 50 && plan.sourceIndexes(of: 600).last == 588)
        // Tall, wide and tiny pictures.
        plan = try #require(AnimationPlan.make(sourceFrames: 10, sourceWidth: 100, sourceHeight: 4000, limits: limits))
        #expect(plan.height == 380 && plan.width == 10)
        plan = try #require(AnimationPlan.make(sourceFrames: 2, sourceWidth: 1, sourceHeight: 1, limits: limits))
        #expect(plan.frameCount == 2 && plan.totalBytes == 8)
        // The frame count alone can be the bound.
        plan = try #require(AnimationPlan.make(sourceFrames: 1000, sourceWidth: 16, sourceHeight: 16, limits: limits))
        #expect(plan.frameCount <= 120 && plan.step == 9 && plan.frameCount == 112)
        // Every plan holds both bounds, whatever the source says.
        for frames in [2, 3, 119, 120, 121, 500, 100_000] {
            for (width, height) in [(1, 1), (380, 380), (512, 512), (4096, 4096), (65_536, 2), (3, 65_536)] {
                guard let made = AnimationPlan.make(sourceFrames: frames, sourceWidth: width, sourceHeight: height, limits: limits) else { continue }
                #expect(made.totalBytes <= limits.byteBudget && made.frameCount <= limits.maxFrames && made.frameCount >= 2)
                #expect(max(made.width, made.height) <= limits.maxPixelSize && made.step >= 1)
                #expect(made.sourceIndexes(of: frames).count == made.frameCount && (made.sourceIndexes(of: frames).last ?? frames) < frames)
            }
        }
        // Nothing to animate, or no room for two frames: the tile keeps its still picture.
        #expect(AnimationPlan.make(sourceFrames: 1, sourceWidth: 300, sourceHeight: 200, limits: limits) == nil)
        #expect(AnimationPlan.make(sourceFrames: 0, sourceWidth: 300, sourceHeight: 200, limits: limits) == nil)
        #expect(AnimationPlan.make(sourceFrames: 10, sourceWidth: 0, sourceHeight: 200, limits: limits) == nil)
        #expect(AnimationPlan.make(sourceFrames: 10, sourceWidth: 1 << 20, sourceHeight: 200, limits: limits) == nil)
        limits.byteBudget = 380 * 214 * 4 * 2 - 1
        #expect(AnimationPlan.make(sourceFrames: 10, sourceWidth: 1920, sourceHeight: 1080, limits: limits) == nil)
        limits.byteBudget += 1
        #expect(AnimationPlan.make(sourceFrames: 10, sourceWidth: 1920, sourceHeight: 1080, limits: limits)?.frameCount == 2)
    }

    @Test func delaysFollowTheFileWithinReason() {
        #expect(AnimationPlan.delay(0.04) == 0.04)
        #expect(AnimationPlan.delay(nil) == 0.1 && AnimationPlan.delay(0) == 0.1 && AnimationPlan.delay(0.01) == 0.1)
        #expect(AnimationPlan.delay(-1) == 0.1 && AnimationPlan.delay(.nan) == 0.1 && AnimationPlan.delay(.infinity) == 0.1)
        #expect(AnimationPlan.delay(60) == 5)
        #expect(AnimatedPreview.mayAnimate(path: "/x/preview.gif") && AnimatedPreview.mayAnimate(path: "/x/PREVIEW.GIF"))
        #expect(!AnimatedPreview.mayAnimate(path: "/x/preview.jpg") && !AnimatedPreview.mayAnimate(path: "/x/gif"))
    }

    @Test func aGIFIsDecodedWithinTheLimits() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let file = sandbox.root.appendingPathComponent("preview.gif")
        try writeTestGIF(to: file, frames: 30, width: 640, height: 360, delay: 0.05)
        // Whole, scaled to the tile.
        let whole = try #require(AnimatedPreview.decode(path: file.path))
        #expect(whole.frames.count == 30 && whole.delays.count == 30)
        #expect(whole.frames.allSatisfy { $0.width == 380 && abs($0.height - 214) <= 1 })
        #expect(whole.delays.allSatisfy { abs($0 - 0.05) < 0.001 } && abs(whole.duration - 1.5) < 0.01)
        #expect(whole.cost == whole.frames.reduce(0) { $0 + $1.bytesPerRow * $1.height } && whole.cost <= AnimationLimits().byteBudget)

        // A budget for seven frames: every fifth frame, each staying as long as the five it stands for.
        var limits = AnimationLimits()
        limits.byteBudget = 380 * 214 * 4 * 7
        let thinned = try #require(AnimatedPreview.decode(path: file.path, limits: limits))
        #expect(thinned.frames.count == 6 && thinned.cost <= limits.byteBudget)
        #expect(thinned.delays.allSatisfy { abs($0 - 0.25) < 0.001 } && abs(thinned.duration - whole.duration) < 0.01)
        // Fewer frames at most.
        limits = AnimationLimits()
        limits.maxFrames = 4
        #expect(AnimatedPreview.decode(path: file.path, limits: limits)?.frames.count == 4)
        // Smaller frames.
        limits = AnimationLimits()
        limits.maxPixelSize = 64
        #expect(AnimatedPreview.decode(path: file.path, limits: limits)?.frames.first?.width == 64)

        // What is not decoded at all.
        limits = AnimationLimits()
        limits.maxFileBytes = 10
        #expect(AnimatedPreview.decode(path: file.path, limits: limits) == nil)
        #expect(AnimatedPreview.decode(path: file.path, shouldStop: { true }) == nil)
        #expect(AnimatedPreview.decode(path: sandbox.root.appendingPathComponent("missing.gif").path) == nil)
        let still = sandbox.root.appendingPathComponent("still.gif")
        try writeTestGIF(to: still, frames: 1, width: 64, height: 64, delay: 0.1)
        #expect(AnimatedPreview.decode(path: still.path) == nil)
        // A file that is named like a GIF and is none.
        let text = try sandbox.file("text.gif", "GIF89a is not what this is")
        #expect(AnimatedPreview.decode(path: text.path) == nil)
        let png = sandbox.root.appendingPathComponent("picture.gif")
        guard let destination = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil),
              let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let image = context.makeImage() else {
            Issue.record("could not make a PNG")
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(AnimatedPreview.decode(path: png.path) == nil)
    }

    @Test func framesOfVideosAreNamedByTheFileAndKeptWithinABound() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let name = VideoFrameCache.fileName(videoPath: "/library/items/local-1/Мой ролик.mp4", size: 1234, modified: 1_700_000_000.9)
        #expect(name.hasSuffix("-1234-1700000000.jpg") && name.count == 16 + "-1234-1700000000.jpg".count)
        #expect(!name.contains("/") && name.allSatisfy { $0.isASCII })
        #expect(name == VideoFrameCache.fileName(videoPath: "/library/items/local-1/Мой ролик.mp4", size: 1234, modified: 1_700_000_000.1))
        #expect(name != VideoFrameCache.fileName(videoPath: "/library/items/local-2/Мой ролик.mp4", size: 1234, modified: 1_700_000_000))
        #expect(name != VideoFrameCache.fileName(videoPath: "/library/items/local-1/Мой ролик.mp4", size: 1235, modified: 1_700_000_000))
        #expect(name != VideoFrameCache.fileName(videoPath: "/library/items/local-1/Мой ролик.mp4", size: 1234, modified: 1_700_000_001))
        #expect(VideoFrameCache.frameTime(duration: 10) == 1 && VideoFrameCache.frameTime(duration: 600) == 3)
        #expect(VideoFrameCache.frameTime(duration: 0) == 0 && VideoFrameCache.frameTime(duration: .nan) == 0)

        // Nothing is there for a video nobody made a frame of; a missing video has no name.
        var cache = VideoFrameCache(directory: sandbox.root.appendingPathComponent("cache/video-frames", isDirectory: true))
        let video = try sandbox.file("clip.mp4", "not a video")
        #expect(cache.cachedFrame(for: video.path) == nil)
        #expect(cache.cachedFrame(for: sandbox.root.appendingPathComponent("gone.mp4").path) == nil)

        // The folder is kept within its bound; the frames used longest ago go, other files stay.
        try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        for index in 0..<6 {
            let file = cache.directory.appendingPathComponent(String(format: "%016x-10-%d.jpg", index, index))
            try Data(repeating: 1, count: 1000).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000 + Double(index) * 100)], ofItemAtPath: file.path)
        }
        try Data(repeating: 2, count: 5000).write(to: cache.directory.appendingPathComponent("notes.txt"))
        cache.maximumBytes = 3500
        cache.evict()
        let left = try FileManager.default.contentsOfDirectory(atPath: cache.directory.path).sorted()
        #expect(left == ["0000000000000003-10-3.jpg", "0000000000000004-10-4.jpg", "0000000000000005-10-5.jpg", "notes.txt"])
    }

    /// A clip of the repository (`content/test-clips`, made locally and not committed), found
    /// from this file.
    static let clip: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("content/test-clips/drift-2560x1664-30fps-h264.mp4")

    @Test(.enabled(if: FileManager.default.fileExists(atPath: PreviewBoundsTests.clip.path)))
    func aFrameOfAVideoIsMadeOnceAndNeverInsideTheItem() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let item = try sandbox.folder("items/local-1")
        let video = item.appendingPathComponent("clip.mp4")
        try FileManager.default.copyItem(at: Self.clip, to: video)
        let before = try FileManager.default.contentsOfDirectory(atPath: item.path)
        let cache = VideoFrameCache(directory: sandbox.root.appendingPathComponent("cache/video-frames", isDirectory: true))
        let frame = try await cache.makeFrame(for: video.path)
        #expect(frame.path.hasPrefix(cache.directory.path + "/") && frame.pathExtension == "jpg")
        #expect(cache.cachedFrame(for: video.path) == frame)
        let source = try #require(CGImageSourceCreateWithURL(frame as CFURL, nil))
        let picture = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(max(picture.width, picture.height) == 640 && picture.height > 300)
        // The item folder holds what it held; the frame lies in the cache folder alone.
        #expect(try FileManager.default.contentsOfDirectory(atPath: item.path) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.directory.path) == [frame.lastPathComponent])
        // A second call makes nothing new.
        let modified = try frame.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let again = try await cache.makeFrame(for: video.path)
        #expect(again == frame)
        #expect(try frame.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == modified)
        // A file AVFoundation cannot read gives no frame and leaves nothing behind.
        let broken = try sandbox.file("items/local-1/broken.mp4", "not a video")
        await #expect(throws: (any Error).self) { try await cache.makeFrame(for: broken.path) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.directory.path) == [frame.lastPathComponent])
    }
}
