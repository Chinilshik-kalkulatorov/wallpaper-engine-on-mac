import Foundation
import Testing
@testable import LibraryKit

// The pages below are small synthetic copies of the markup of public Steam Community pages as it
// was on 2026-11-18 (a public favourites page, a public "own files" page and a public collection).
// The subscriptions page needs a sign-in and could not be fetched; its fixture follows the
// description in docs/03-library-recovery.md. Ids and titles are made up.

enum Pages {
    static func hover(_ id: String, _ title: String) -> String {
        """
        \t\t\t<script>
        \t\t\t\tSharedFileBindMouseHover( "sharedfile_\(id)", false, {"id":"\(id)","title":\(jsonString(title)),"description":"a {brace} and a \\"quote\\"","user_subscribed":false,"user_favorited":false,"played":false,"appid":431960} );
        \t\t\t</script>
        """
    }

    static func gridItem(_ id: String, _ title: String, app: String = "431960") -> String {
        """
        \t\t\t<div data-panel="{&quot;type&quot;:&quot;PanelGroup&quot;}" class="workshopItem">
        \t\t\t<a href="https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)" class="ugc" data-appid="\(app)" data-publishedfileid="\(id)">
        \t\t\t\t<div id="sharedfile_\(id)" class="workshopItemPreviewHolder ">
        \t\t\t\t\t<img class="workshopItemPreviewImage " src="https://images.steamusercontent.com/ugc/1/AB/?imw=200&imh=200&ima=fit">
        \t\t\t\t</div>
        \t\t\t</a>
        \t\t\t<img class="fileRating" src="https://community.fastly.steamstatic.com/public/images/sharedfiles/5-star.png?v=2" />
        \t\t\t<a data-panel="{&quot;focusable&quot;:false}" href="https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)" class="item_link"><div class="workshopItemTitle ellipsis">\(title.replacingOccurrences(of: "&", with: "&amp;"))</div></a>
        \t\t\t<div class="workshopItemApp">Wallpaper Engine</div>
        \t\t\t</div>
        \(hover(id, title))
        """
    }

    static func grid(_ items: [(String, String)], parameters: String, paging: String, extra: String = "") -> String {
        """
        <!DOCTYPE html>
        <html class=" responsive" lang="en">
        <head><meta http-equiv="Content-Type" content="text/html; charset=UTF-8"><title>Steam Community :: Someone :: Workshop Items</title></head>
        <body class="flat_page responsive_page">
        <!-- a comment with <a href="https://steamcommunity.com/sharedfiles/filedetails/?id=666666" class="ugc" data-publishedfileid="666666">a decoy</a> -->
        <a class="global_action_link" href="https://steamcommunity.com/login/home/?goto=id%2Fsomeone%2Fmyworkshopfiles%2F">Sign in</a>
        <script type="text/javascript">
        \tvar paramsGET = \(parameters);
        </script>
        <div class="workshopBrowsePaging">
        \t<div class="workshopBrowsePagingInfo">\(paging)</div>
        \t<div class="workshopBrowsePagingControls"><span class="page_current">1</span><a class="pagelink" href="?appid=431960&numperpage=30&p=2">2</a></div>
        </div>
        <div class="workshopBrowseItems">
        \(items.map { gridItem($0.0, $0.1) }.joined(separator: "\n"))
        \(extra)
        </div>
        </body></html>
        """
    }

    static func collection(id: String, title: String, items: [(String, String)], count: Int) -> String {
        let children = items.map { item in
            """
            \t<div data-panel="{&quot;type&quot;:&quot;PanelGroup&quot;}" id="sharedfile_\(item.0)" class="collectionItem">
            \t\t<div class="workshopItem"><a href="https://steamcommunity.com/sharedfiles/filedetails/?id=\(item.0)"><div class="workshopItemPreviewHolder  "><img class="workshopItemPreviewImage" src="https://images.steamusercontent.com/ugc/1/CD/"></div></a></div>
            \t\t<div class="collectionItemDetails">
            \t\t\t<a href="https://steamcommunity.com/sharedfiles/filedetails/?id=\(item.0)"><div class="workshopItemTitle">\(item.1)</div></a>
            \t\t\t<div class="workshopItemAuthor">Created by <span class="workshopItemAuthorName"><a href="https://steamcommunity.com/id/someone/myworkshopfiles?appid=431960">Someone</a></span></div>
            \t\t</div>
            \t\t<div class="subscriptionControls"><a onclick="SubscribeCollectionItem( '\(item.0)', '431960' );" id="SubscribeItemBtn\(item.0)" class="general_btn subscribe "></a></div>
            \t</div>
            \(hover(item.0, item.1))
            """
        }.joined(separator: "\n")
        return """
            <!DOCTYPE html>
            <html><head><title>Steam Workshop::\(title)</title></head><body>
            <a href="https://steamcommunity.com/login/home/?goto=sharedfiles%2Ffiledetails%2F%3Fid%3D\(id)">Sign in</a>
            <script type="text/javascript"> var publishedfileid = '\(id)'; var searchText = ""; </script>
            <div class="workshopItemDetailsHeader"><div class="workshopItemTitle">\(title)</div></div>
            <a href="https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)" class="sectionTab active">Description</a>
            <div class="workshopItemDescriptionTitle">Items <span class="childCount">(\(count))</span></div>
            <div class="collectionChildren">
            \(children)
            </div>
            <div class="parentCollections"><a href="https://steamcommunity.com/sharedfiles/filedetails/?id=555555"><div class="workshopItemTitle">A collection that links here</div></a></div>
            </body></html>
            """
    }

    static func subscriptions(_ items: [(String, String)], withIDs: Bool, paging: String, page: Int) -> String {
        let blocks = items.map { item in
            """
            <div \(withIDs ? "id=\"Subscription\(item.0)\" " : "")class="workshopItemSubscription">
            \t<div class="workshopItemSubscriptionPreview"><a href="https://steamcommunity.com/sharedfiles/filedetails/?id=\(item.0)"><img class="backgroundImg" src="https://images.steamusercontent.com/ugc/1/EF/"></a></div>
            \t<div class="workshopItemSubscriptionDetails">
            \t\t<a href="https://steamcommunity.com/sharedfiles/filedetails/?id=\(item.0)"><div class="workshopItemTitle">\(item.1)</div></a>
            \t\t<div class="workshopItemDate">Subscribed on Nov 2, 2022 @ 3:15pm</div>
            \t</div>
            \t<div class="subscriptionControls"><a class="general_btn" onclick="UnsubscribeItem( '\(item.0)', '431960' );">Unsubscribe</a></div>
            </div>
            """
        }.joined(separator: "\n")
        return """
            <!DOCTYPE html><html><head><title>Steam Community :: Me :: Workshop Items</title></head><body>
            <input type="hidden" name="sessionid" value="0123456789abcdef01234567">
            <script>var paramsGET = {"appid":"431960","browsefilter":"mysubscriptions","sortmethod":"subscriptiondate","numperpage":"30","p":"\(page)"};</script>
            <div class="workshopBrowsePagingInfo">\(paging)</div>
            <a class="general_btn" onclick="UnsubscribeAll()">Unsubscribe From All</a>
            \(blocks)
            </body></html>
            """
    }

    static func webArchive(html: String, address: String, binary: Bool = true) throws -> Data {
        let archive: [String: Any] = [
            "WebMainResource": [
                "WebResourceData": Data(html.utf8),
                "WebResourceURL": address,
                "WebResourceMIMEType": "text/html",
                "WebResourceTextEncodingName": "UTF-8",
                "WebResourceFrameName": "",
            ],
            "WebSubresources": [["WebResourceURL": "https://community.fastly.steamstatic.com/a.css", "WebResourceData": Data("a{}".utf8), "WebResourceMIMEType": "text/css"]],
        ]
        return try PropertyListSerialization.data(fromPropertyList: archive, format: binary ? .binary : .xml, options: 0)
    }
}

@Suite struct HTMLScannerTests {
    @Test func tagsAttributesTextAndScriptsAreSeen() {
        var opened: [String] = []
        var texts: [String] = []
        var scripts: [String] = []
        var closed: [String] = []
        var link: [String: String] = [:]
        HTMLScanner.scan("""
            <!DOCTYPE html><!-- <p>hidden</p> --><P class='a b' data-x="1 &amp; 2" disabled>Hello &lt;you&gt;</p>
            <a href=plain.html title="x > y">go</a><br/><script type="text/javascript">if (a < b) { var s = "</div>"; }</SCRIPT>
            <style>p > a { color: red }</style>3 < 4 <unfinished
            """) { token in
            switch token {
            case .open(let name, let attributes):
                opened.append(name)
                if name == "p" || name == "a" { link.merge(attributes) { $1 } }
            case .close(let name): closed.append(name)
            case .text(let text): texts.append(text)
            case .script(let text): scripts.append(text)
            }
        }
        #expect(opened.prefix(5) == ["p", "a", "br", "script", "style"])
        #expect(closed == ["p", "a", "script", "style"])
        #expect(link["class"] == "a b")
        #expect(link["data-x"] == "1 & 2")
        #expect(link["disabled"] == "")
        #expect(link["href"] == "plain.html")
        #expect(link["title"] == "x > y")
        #expect(scripts == ["if (a < b) { var s = \"</div>\"; }"])
        #expect(texts.contains("Hello &lt;you&gt;"))
        #expect(!texts.joined().contains("hidden"))
        #expect(!texts.joined().contains("color: red"))
        #expect(texts.joined().contains("3 < 4"))
    }

    @Test func entitiesAreDecoded() {
        #expect(HTMLScanner.decodeEntities("Tom &amp; Jerry &lt;3 &quot;x&quot; &#39;y&#39; &#x416;&nbsp;z") == "Tom & Jerry <3 \"x\" 'y' Ж z")
        #expect(HTMLScanner.decodeEntities("AT&T & co; &unknown; &#xZZ; &") == "AT&T & co; &unknown; &#xZZ; &")
        #expect(HTMLScanner.decodeEntities("plain") == "plain")
    }

    @Test func numbersAreReadWithTheirThousandsSeparators() {
        #expect(WantedSource.numbers(in: "Showing 1-30 of 299 entries") == [1, 30, 299])
        #expect(WantedSource.numbers(in: "Showing 991-1,020 of 1,052 entries") == [991, 1020, 1052])
        #expect(WantedSource.numbers(in: "1–30 из 1 052") == [1, 30, 1052])
        #expect(WantedSource.numbers(in: "1–30 из 1\u{A0}052") == [1, 30, 1052])
        #expect(WantedSource.numbers(in: "Showing 1-18 of 18 entries") == [1, 18, 18])
        #expect(WantedSource.numbers(in: "(17)") == [17])
        #expect(WantedSource.numbers(in: "none") == [])
        #expect(WantedSource.numbers(in: "12 345 678 and 1234,567") == [12_345_678, 1234, 567])
    }
}

@Suite struct SavedPageTests {
    @Test func aFavouritesPageGivesIdsTitlesAndItsPlaceInTheList() {
        let html = Pages.grid([("2245159378", "Chillhop Room"), ("1111", "Tom & Jerry \"deluxe\""), ("2222", "Ночь")],
                              parameters: "{\"appid\":\"431960\",\"browsefilter\":\"myfavorites\",\"numperpage\":\"30\",\"p\":\"2\"}",
                              paging: "Showing 31-33 of 54 entries",
                              extra: Pages.gridItem("3333", "A mod of another game", app: "480"))
        let page = WantedSource.parsePage(html: html)
        #expect(page.kind == .favourites)
        #expect(page.entries.map(\.workshopID) == ["2245159378", "1111", "2222"])
        #expect(page.entries.map(\.title) == ["Chillhop Room", "Tom & Jerry \"deluxe\"", "Ночь"])
        #expect(page.declaredTotal == 54)
        #expect(page.rangeFirst == 31)
        #expect(page.rangeLast == 33)
        #expect(page.page == 2)
        #expect(page.perPage == 30)
        #expect(page.collectionID == nil)
        #expect(page.notes == ["1 items of other applications were left out"])
    }

    @Test func aGridWithoutAFilterDoesNotClaimToBeAList() {
        let html = Pages.grid([("10", "Mine")], parameters: "{\"appid\":\"431960\",\"numperpage\":\"30\"}", paging: "Showing 1-1 of 1 entries")
        let page = WantedSource.parsePage(html: html)
        #expect(page.kind == .unknownList)
        #expect(page.entries.map(\.workshopID) == ["10"])
        #expect(page.page == 1)
        let own = WantedSource.parsePage(html: Pages.grid([("10", "Mine")], parameters: "{\"appid\":\"431960\",\"browsefilter\":\"myfiles\"}", paging: "Showing 1-1 of 1 entries"))
        #expect(own.kind == .ownFiles)
    }

    @Test func aCollectionPageGivesItsItemsInOrderAndNothingFromTheMargins() {
        let html = Pages.collection(id: "900100", title: "Evening set", items: [("30", "Third"), ("10", "First"), ("20", "Second")], count: 3)
        let page = WantedSource.parsePage(html: html)
        #expect(page.kind == .collection)
        #expect(page.collectionID == "900100")
        #expect(page.collectionTitle == "Evening set")
        #expect(page.entries.map(\.workshopID) == ["30", "10", "20"])
        #expect(page.entries.map(\.title) == ["Third", "First", "Second"])
        #expect(page.declaredTotal == 3)
        #expect(!page.entries.contains { $0.workshopID == "555555" || $0.workshopID == "900100" })
    }

    @Test(arguments: [true, false])
    func aSubscriptionsPageIsReadWithOrWithoutBlockIds(withIDs: Bool) {
        let html = Pages.subscriptions([("501", "Newest"), ("502", "Older"), ("503", "Oldest")], withIDs: withIDs, paging: "Showing 31-60 of 1,052 entries", page: 2)
        let page = WantedSource.parsePage(html: html)
        #expect(page.kind == .subscriptions)
        #expect(page.entries.map(\.workshopID) == ["501", "502", "503"])
        #expect(page.entries.map(\.title) == ["Newest", "Older", "Oldest"])
        #expect(page.declaredTotal == 1052)
        #expect(page.page == 2)
        #expect(page.notes.isEmpty)
    }

    @Test func aRussianPageIsReadTheSameWay() {
        let html = Pages.grid([("7", "Семь")], parameters: "{\"appid\":\"431960\",\"browsefilter\":\"myfavorites\",\"numperpage\":\"30\",\"l\":\"russian\"}",
                              paging: "1–30 из 1 052")
        let page = WantedSource.parsePage(html: html)
        #expect(page.declaredTotal == 1052)
        #expect(page.rangeLast == 30)
        #expect(page.page == 1)
    }

    @Test func theSignInPageIsRecognised() {
        let html = """
            <!DOCTYPE html><html><head><title>Sign In</title></head><body>
            <div data-featuretarget="login" data-props="{}"></div><a href="https://steamcommunity.com/login/home/?goto=my%2Fmyworkshopfiles">x</a>
            </body></html>
            """
        #expect(WantedSource.parsePage(html: html).kind == .signIn)
        #expect(libraryError { _ = try WantedPageSet.combine([("subs-01.html", WantedSource.parsePage(html: html))]) }?.kind == "invalid")
    }

    @Test func anUnknownLayoutFallsBackToItemLinksAndSaysSo() {
        let html = """
            <html><body><script>var paramsGET = {"appid":"431960","browsefilter":"mysubscriptions","p":"1"};</script>
            <ul><li><a href="https://steamcommunity.com/sharedfiles/filedetails/?id=41&searchtext=">One</a></li>
            <li><a href="https://steamcommunity.com/sharedfiles/filedetails/?id=42">Two</a> <a href="https://steamcommunity.com/sharedfiles/filedetails/?id=41">again</a></li>
            <li><a href="https://steamcommunity.com/app/431960?appid=99">not an item</a></li></ul></body></html>
            """
        let page = WantedSource.parsePage(html: html)
        #expect(page.kind == .subscriptions)
        #expect(page.entries.map(\.workshopID) == ["41", "42"])
        #expect(page.notes.count == 1)
        #expect(page.notes.first?.contains("not recognised") == true)
    }

    @Test func hostileMarkupDoesNotGetIdsIn() {
        let html = """
            <html><body><div class="workshopBrowseItems">
            <a class="ugc" data-publishedfileid="12abc">x</a><a class="ugc" data-publishedfileid="-5">y</a>
            <a class="ugc" data-publishedfileid="99999999999999999999999">z</a><a class="ugc" data-publishedfileid="0">zero</a>
            <a class="ugc" data-publishedfileid="77" data-appid="431960">ok</a>
            <div class="collectionItem" id="sharedfile_../../etc">bad</div>
            <script>SharedFileBindMouseHover( "sharedfile_77", false, {"id":"77","title":"ok \\u202e evil"</script>
            <script>SharedFileBindMouseHover( "x", false, {{{{</script>
            </div></body></html>
            """
        let page = WantedSource.parsePage(html: html)
        #expect(page.entries.map(\.workshopID) == ["77"])
        #expect(page.kind == .unknownList)
    }

    @Test func aWebArchiveIsReadLikeThePageItHolds() throws {
        let html = Pages.grid([("61", "Sixty-one"), ("62", "Sixty-two")], parameters: "{\"appid\":\"431960\",\"numperpage\":\"30\"}", paging: "Showing 31-32 of 32 entries")
        let address = "https://steamcommunity.com/id/someone/myworkshopfiles/?appid=431960&browsefilter=myfavorites&numperpage=30&p=2"
        for binary in [true, false] {
            let data = try Pages.webArchive(html: html, address: address, binary: binary)
            #expect(data.starts(with: Array("bplist".utf8)) == binary)
            let parsed = try WantedSource.parse(data)
            #expect(parsed.format == .webArchive)
            let page = try #require(parsed.page)
            // The page itself does not say which list it is; the address in the archive does.
            #expect(page.kind == .favourites)
            #expect(page.page == 2)
            #expect(parsed.entries.map(\.workshopID) == ["61", "62"])
        }
        let collection = try WantedSource.parse(try Pages.webArchive(html: Pages.collection(id: "900100", title: "T", items: [("1", "a")], count: 1),
                                                                     address: "https://steamcommunity.com/sharedfiles/filedetails/?id=900100"))
        #expect(collection.page?.collectionID == "900100")
        #expect(libraryError { _ = try WantedSource.parse(Data("bplist00garbage".utf8)) }?.kind == "invalid")
        let empty = try PropertyListSerialization.data(fromPropertyList: ["Other": 1], format: .binary, options: 0)
        #expect(libraryError { _ = try WantedSource.parse(empty) }?.kind == "invalid")
    }

    @Test func aTextListTakesIdsAddressesAndConsoleLines() throws {
        let text = """
            \u{FEFF}# my list
            123456789
            https://steamcommunity.com/sharedfiles/filedetails/?id=2245159378&searchtext=
            steam://url/CommunityFilePage/777
            workshop_download_item 431960 888
            11, 12;13\t14
            // a comment
            123456789
            hello world
            https://steamcommunity.com/app/431960
            12 notanid
            """
        let parsed = try WantedSource.parse(Data(text.utf8))
        #expect(parsed.format == .text)
        #expect(parsed.page == nil)
        #expect(parsed.entries.map(\.workshopID) == ["123456789", "2245159378", "777", "888", "11", "12", "13", "14"])
        #expect(parsed.rejectedLines.count == 3)
        #expect(parsed.rejectedLines.first?.hasPrefix("line 9:") == true)
        #expect(WorkshopID.fromAddressOrID("https://steamcommunity.com/workshop/filedetails/?appid=431960&id=55") == "55")
        #expect(WorkshopID.fromAddressOrID("https://steamcommunity.com/sharedfiles/filedetails/?appid=431960") == nil)
        #expect(WorkshopID.normalize("007") == "7")
        #expect(WorkshopID.normalize("0") == nil)
        #expect(WorkshopID.normalize("１２３") == nil)       // full-width digits are not an id
    }

    @Test func pagesAreJoinedInPageOrderAndGapsAreNamed() throws {
        func page(_ number: Int, _ ids: [String], total: Int) -> SavedPage {
            WantedSource.parsePage(html: Pages.subscriptions(ids.map { ($0, "T\($0)") }, withIDs: true,
                                                             paging: "Showing \((number - 1) * 30 + 1)-\(number * 30) of \(total) entries", page: number))
        }
        // Given out of order, with page 2 of 4 missing and an id that moved between two saves.
        let set = try WantedPageSet.combine([("c.html", page(3, ["7", "8"], total: 100)), ("a.html", page(1, ["1", "2", "3"], total: 100)),
                                             ("d.html", page(4, ["8", "9"], total: 100))])
        #expect(set.kind == .subscriptions)
        #expect(set.entries.map(\.workshopID) == ["1", "2", "3", "7", "8", "9"])
        #expect(set.declaredTotal == 100)
        #expect(set.missingPages == [2])
        #expect(set.isComplete == false)

        let whole = try WantedPageSet.combine([("b.html", page(2, ["31"], total: 31)), ("a.html", page(1, (1...30).map { String($0) }, total: 31))])
        #expect(whole.entries.count == 31)
        #expect(whole.entries.first?.workshopID == "1")
        #expect(whole.missingPages.isEmpty)
        #expect(whole.isComplete == true)

        let favourites = WantedSource.parsePage(html: Pages.grid([("5", "x")], parameters: "{\"browsefilter\":\"myfavorites\"}", paging: "Showing 1-1 of 1 entries"))
        #expect(libraryError { _ = try WantedPageSet.combine([("a", page(1, ["1"], total: 1)), ("b", favourites)]) }?.kind == "invalid")
        #expect(libraryError { _ = try WantedPageSet.combine([]) }?.kind == "invalid")
    }
}

@Suite struct WantedListTests {
    @Test func aListKeepsItsOrderAndGivesEveryIdAnItem() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/52"), title: "Already here"))
        let summary = try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: "2 saved pages", declaredTotal: 4,
                                               entries: [WantedEntry(workshopID: "53", title: "Third"), WantedEntry(workshopID: "51", title: "First"),
                                                         WantedEntry(workshopID: "52"), WantedEntry(workshopID: "0053")])
        #expect(summary.total == 3)
        #expect(summary.added == 3)
        #expect(summary.present == 1)
        #expect(summary.favouritesMarked == 0)
        let items = try store.wantedItems(list: "subscriptions")
        #expect(items.map(\.workshopID) == ["53", "51", "52"])
        #expect(items.map(\.position) == [1, 2, 3])
        #expect(items.map(\.present) == [false, false, true])
        #expect(items.map(\.title) == ["Third", "First", "Already here"])
        let placeholder = try #require(try store.item(key: "53"))
        #expect(placeholder.filesPresent == false)
        #expect(placeholder.origin == .workshop)
        #expect(placeholder.title == "Third")
        #expect(placeholder.kind == "unknown")
        let list = try #require(try store.wantedLists().first)
        #expect(list.kind == .subscriptions)
        #expect(list.itemCount == 3)
        #expect(list.presentCount == 1)
        #expect(list.declaredTotal == 4)
        #expect(list.source == "2 saved pages")

        // Appending keeps what is there and adds the new ids at the end.
        let appended = try store.saveWantedList(name: "Subscriptions", kind: .subscriptions, source: "more", declaredTotal: nil,
                                                entries: [WantedEntry(workshopID: "51"), WantedEntry(workshopID: "54")], append: true)
        #expect(appended.added == 1)
        #expect(appended.alreadyListed == 1)
        #expect(try store.wantedItems(list: "subscriptions").map(\.workshopID) == ["53", "51", "52", "54"])
        // Without append the list is replaced.
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "54")])
        #expect(try store.wantedItems(list: "subscriptions").map(\.workshopID) == ["54"])
        #expect(try store.item(key: "53") != nil)       // the item stays known

        #expect(libraryError { try store.saveWantedList(name: "x", kind: .custom, source: nil, declaredTotal: nil, entries: [WantedEntry(workshopID: "abc")]) }?.kind == "invalid")
        #expect(libraryError { _ = try store.wantedItems(list: "nope") }?.kind == "notFound")
        try store.deleteWantedList(name: "subscriptions")
        #expect(try store.wantedLists().isEmpty)
        #expect(libraryError { try store.deleteWantedList(name: "subscriptions") }?.kind == "notFound")
    }

    @Test func aFavouritesListMarksFavouritesInItsOrder() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try makeStore(scratch)
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/61")))
        try store.addFavourite(key: "61")
        let summary = try store.saveWantedList(name: "favourites", kind: .favourites, source: nil, declaredTotal: nil,
                                               entries: ["63", "61", "62"].map { WantedEntry(workshopID: $0) })
        #expect(summary.favouritesMarked == 2)
        #expect(try store.favourites().map(\.key) == ["61", "63", "62"])
        var query = ItemQuery()
        query.favourite = true
        query.presence = .missing
        #expect(try store.search(query).map(\.key).sorted() == ["62", "63"])
        let unmarked = try store.saveWantedList(name: "second", kind: .favourites, source: nil, declaredTotal: nil,
                                                entries: [WantedEntry(workshopID: "64")], markFavourites: false)
        #expect(unmarked.favouritesMarked == 0)
        #expect(try store.item(key: "64")?.isFavourite == false)
    }
}

@Suite struct PlanTests {
    static let mib = ByteCount.mebibyte

    func record(_ id: String, _ kind: String, mib: Int, title: String) -> WorkshopFileDetails {
        var record = WorkshopFileDetails(workshopID: id, result: 1, fetchedAt: 1)
        record.title = title
        record.kind = kind
        record.fileSize = Int64(mib) * PlanTests.mib
        record.tags = [kind.capitalized]
        record.creatorAppID = 431960
        record.consumerAppID = 431960
        return record
    }

    /// Favourites: 901 video 300 MiB, 902 scene 50, 903 scene 20. Subscriptions: 911 scene 10, 902 again, 912 video 2048,
    /// 913 without metadata, 914 not found by the Workshop (result 9: on his own subscriptions list it may be
    /// private, so it counts as not public), 915 already imported, 916 web 5, 917 a collection.
    func library(_ scratch: Scratch, free: Int64) throws -> LibraryStore {
        var options = LibraryStore.Options()
        options.freeSpace = { _ in free }
        let store = try LibraryStore(root: scratch.sub("library"), options: options)
        try store.saveWantedList(name: "favourites", kind: .favourites, source: nil, declaredTotal: nil, entries: ["901", "902", "903"].map { WantedEntry(workshopID: $0) })
        try store.saveWantedList(name: "subscriptions", kind: .subscriptions, source: nil, declaredTotal: nil,
                                 entries: ["911", "902", "912", "913", "914", "915", "916", "917"].map { WantedEntry(workshopID: $0, title: "page title \($0)") })
        var collection = record("917", "scene", mib: 1, title: "A collection")
        collection.creatorAppID = 766
        collection.kind = nil
        try store.saveMetadata([
            record("901", "video", mib: 300, title: "Fav video"), record("902", "scene", mib: 50, title: "Fav scene"),
            record("903", "scene", mib: 20, title: "Small fav scene"), record("911", "scene", mib: 10, title: "Sub scene"),
            record("912", "video", mib: 2048, title: "Huge video"), WorkshopFileDetails(workshopID: "914", result: 9, fetchedAt: 1),
            record("915", "video", mib: 1, title: "Have it"), record("916", "web", mib: 5, title: "Web clock"), collection,
        ])
        var copy = ImportOptions()
        copy.verification = .quick
        try store.importItem(from: makeVideoItem(at: scratch.sub("src/915"), title: "Have it"), options: copy)
        return store
    }

    @Test func thePlanOrdersTotalsAndFitsWhatTheSpaceAllows() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch, free: 6 * ByteCount.gibibyte)
        let plan = try store.sizePlan()
        #expect(plan.order == .favouritesFirst)
        #expect(plan.lists == ["favourites", "subscriptions"])
        let wanted = plan.rows.filter { $0.status == .wanted }
        // Favourites first (scenes by size, then the video), then scenes, web, video, and what has no kind yet.
        #expect(wanted.map(\.workshopID) == ["903", "902", "901", "911", "916", "912", "913"])
        #expect(wanted.map(\.favourite) == [true, true, true, false, false, false, false])
        #expect(wanted.compactMap(\.cumulativeBytes).map { $0 / PlanTests.mib } == [20, 70, 370, 380, 385, 2433])
        #expect(plan.rows.first { $0.workshopID == "902" }?.lists == ["favourites", "subscriptions"])
        #expect(plan.rows.first { $0.workshopID == "915" }?.status == .present)
        #expect(plan.rows.first { $0.workshopID == "914" }?.status == .notPublic)
        #expect(plan.rows.first { $0.workshopID == "917" }?.status == .notAWallpaper)
        #expect(plan.rows.first { $0.workshopID == "913" }?.title == "page title 913")
        #expect(plan.rows.first { $0.workshopID == "913" }?.sizeBytes == nil)
        #expect(plan.rows.count == 10)

        #expect(plan.wantedCount == 7)
        #expect(plan.wantedBytes == 2433 * PlanTests.mib)
        #expect(plan.unknownSizeCount == 1)
        #expect(plan.presentCount == 1)
        #expect(plan.unavailableCount == 1)
        #expect(plan.notPublicCount == 1)
        let scene = try #require(plan.totals.first { $0.kind == "scene" })
        #expect(scene.count == 3)
        #expect(scene.wanted == 3)
        #expect(scene.wantedBytes == 80 * PlanTests.mib)
        let video = try #require(plan.totals.first { $0.kind == "video" })
        #expect(video.count == 3)
        #expect(video.present == 1)
        #expect(video.wantedBytes == 2348 * PlanTests.mib)
        let unknown = try #require(plan.totals.first { $0.kind == "unknown" })
        #expect(unknown.unknownSize == 1)
        #expect(unknown.unavailable == 1)
        #expect(unknown.notPublic == 1)
        #expect(plan.totals.map(\.kind) == ["scene", "web", "video", "unknown"])

        // 6 GiB free, 5 GiB must stay free, 827 MiB are set aside for the base: 197 MiB are left.
        #expect(plan.budget.freeBytes == 6 * ByteCount.gibibyte)
        #expect(plan.budget.floorBytes == 5 * ByteCount.gibibyte)
        #expect(plan.budget.baseReserveBytes == LibraryStore.baseInstallationEstimate)
        #expect(plan.budget.availableBytes == 197 * PlanTests.mib)
        // The 300 MiB video does not fit and is passed over; the small ones after it do.
        #expect(wanted.map(\.fits) == [true, true, false, true, true, false, nil])
        #expect(plan.fitCount == 4)
        #expect(plan.fitBytes == 85 * PlanTests.mib)
    }

    @Test func theBudgetAndTheOrderCanBeChosen() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch, free: 6 * ByteCount.gibibyte)
        let roomy = try store.sizePlan(baseReserveBytes: 0)
        #expect(roomy.budget.availableBytes == 1024 * PlanTests.mib)
        #expect(roomy.fitCount == 5)
        let tight = try store.sizePlan(freeBytes: 4 * ByteCount.gibibyte)
        #expect(tight.budget.availableBytes == 0)
        #expect(tight.fitCount == 0)
        let lowFloor = try store.sizePlan(floorBytes: 0, baseReserveBytes: 0)
        #expect(lowFloor.fitCount == 6)

        let bySize = try store.sizePlan(order: .size).rows.filter { $0.status == .wanted }.map(\.workshopID)
        #expect(bySize == ["916", "911", "903", "902", "901", "912", "913"])
        let byList = try store.sizePlan(order: .list).rows.map(\.workshopID)
        #expect(byList == ["901", "902", "903", "911", "912", "913", "914", "915", "916", "917"])
        let favouritesOnly = try store.sizePlan(lists: ["Favourites"])
        #expect(favouritesOnly.rows.map(\.workshopID) == ["903", "902", "901"])
        #expect(libraryError { _ = try store.sizePlan(lists: ["nope"]) }?.kind == "notFound")
        #expect(try makeStore(scratch, name: "empty").sizePlan().rows.isEmpty)
    }

    @Test func consoleLinesSkipWhatIsHereOrGone() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch, free: 6 * ByteCount.gibibyte)
        let plan = try store.sizePlan()
        let commands = try LibraryStore.downloadCommands(plan: plan)
        #expect(commands.format == .console)
        #expect(commands.files.count == 1)
        // 914 (not public, on his subscriptions list) is kept, after the rows of known size.
        #expect(commands.files[0].text == ["903", "902", "901", "911", "916", "912", "913", "914"].map { "workshop_download_item 431960 \($0)\n" }.joined())
        #expect(commands.itemCount == 8)
        #expect(commands.notPublicIncluded == 1)
        #expect(commands.skippedPresent == 1)
        #expect(commands.skippedUnavailable == 1)
        for absent in ["915", "917"] { #expect(!commands.files[0].text.contains(absent)) }

        var options = LibraryStore.CommandOptions()
        options.fittingOnly = true
        options.consoleCommand = "download_item"
        let fitting = try LibraryStore.downloadCommands(plan: plan, options: options)
        #expect(fitting.files[0].text == ["903", "902", "911", "916"].map { "download_item 431960 \($0)\n" }.joined())
        #expect(fitting.skippedNotFitting == 4)
        options.limit = 2
        #expect(try LibraryStore.downloadCommands(plan: plan, options: options).itemCount == 2)
        options.consoleCommand = "app_install 431960; quit"
        #expect(libraryError { _ = try LibraryStore.downloadCommands(plan: plan, options: options) }?.kind == "invalid")
    }

    @Test func steamCMDScriptsCarryNoLoginData() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let store = try library(scratch, free: 6 * ByteCount.gibibyte)
        let plan = try store.sizePlan()
        var options = LibraryStore.CommandOptions()
        options.format = .steamcmd
        options.itemsPerFile = 3
        options.installDirectory = "/Volumes/External Disk/wallpaper-engine"
        let commands = try LibraryStore.downloadCommands(plan: plan, options: options)
        #expect(commands.files.map(\.name) == ["we-items-001.txt", "we-items-002.txt", "we-items-003.txt"])
        #expect(commands.files.map(\.itemCount) == [3, 3, 2])
        let first = commands.files[0].text
        let lines = first.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("//") }
        #expect(lines == [
            "@ShutdownOnFailedCommand 0",
            "@sSteamCmdForcePlatformType windows",
            "force_install_dir \"/Volumes/External Disk/wallpaper-engine\"",
            "login YOUR_STEAM_LOGIN",
            "workshop_download_item 431960 903",
            "workshop_download_item 431960 902",
            "workshop_download_item 431960 901",
            "quit",
        ])
        for file in commands.files {
            // One login line, with the placeholder; nothing that could be a password or a guard code.
            let loginLines = file.text.split(separator: "\n").filter { $0.hasPrefix("login") }
            #expect(loginLines == ["login YOUR_STEAM_LOGIN"])
            #expect(!file.text.lowercased().contains("set_steam_guard_code"))
            #expect(file.text.hasSuffix("quit\n"))
        }
        options.installDirectory = nil
        let withoutFolder = try LibraryStore.downloadCommands(plan: plan, options: options)
        #expect(withoutFolder.files[0].text.contains("// force_install_dir"))
        #expect(!withoutFolder.files[0].text.contains("\nforce_install_dir"))
        for bad in ["relative/path", "/Volumes/x\"\nlogin someone secret", "/a\u{1B}[0m"] {
            options.installDirectory = bad
            #expect(libraryError { _ = try LibraryStore.downloadCommands(plan: plan, options: options) }?.kind == "invalid")
        }
        options.installDirectory = nil
        options.itemsPerFile = 0
        #expect(libraryError { _ = try LibraryStore.downloadCommands(plan: plan, options: options) }?.kind == "invalid")
    }
}
