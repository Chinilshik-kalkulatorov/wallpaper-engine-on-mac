import Foundation

// Pages in the shapes of Steam's public Workshop pages, written by hand after the ones fetched on
// 2026-12-02 and filled with whatever values the caller gives. They are what an in-memory
// transport answers with: in this package's tests, and in the window app's self-test, which must
// show the Workshop tab without a network. Nothing here is copied from a real page: no id, no
// title, no address; the callers invent every value.

public enum WorkshopSamplePages {
    static let application = Int(SteamGate.appID) ?? 0

    // MARK: Text helpers

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// JSON as Steam writes it into a script element: the three characters that could end the
    /// element are written as escapes.
    static func scriptJSON(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c").replacingOccurrences(of: ">", with: "\\u003e")
            .replacingOccurrences(of: "&", with: "\\u0026")
    }

    static func jsonText(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    static func grouped(_ number: Int64) -> String {
        var digits = Array(String(abs(number)))
        var index = digits.count - 3
        while index > 0 {
            digits.insert(",", at: index)
            index -= 3
        }
        return (number < 0 ? "-" : "") + String(digits)
    }

    /// A size as the item page writes it: three decimals, counted in thousands.
    public static func sizeText(_ bytes: Int64) -> String {
        let value = Double(bytes)
        if value >= 1e9 { return String(format: "%.3f GB", value / 1e9) }
        if value >= 1e6 { return String(format: "%.3f MB", value / 1e6) }
        if value >= 1e3 { return String(format: "%.3f KB", value / 1e3) }
        return "\(bytes) B"
    }

    /// A date as a signed-out classic page writes it: Pacific time, "14 Jul, 2021 @ 9:26am", the
    /// year left out when it is the year of `now`.
    public static func dateText(_ seconds: Int64, now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .gmt
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let hour = parts.hour ?? 0
        let clock = "\(hour % 12 == 0 ? 12 : hour % 12):" + String(format: "%02d", parts.minute ?? 0) + (hour < 12 ? "am" : "pm")
        let day = "\(parts.day ?? 1) \(months[max(0, min(11, (parts.month ?? 1) - 1))])"
        if parts.year == calendar.component(.year, from: now) { return "\(day) @ \(clock)" }
        return "\(day), \(parts.year ?? 2000) @ \(clock)"
    }

    // MARK: The browse page

    /// The query as Steam echoes it in `serverQuery`.
    static func serverQuery(_ query: WorkshopQuery) -> [String: Any] {
        let query = query.normalized
        var served: [String: Any] = [:]
        served["appid"] = application
        served["browse_sort"] = query.sort.browseSort
        served["section"] = query.section.rawValue
        served["page"] = query.page
        served["num_per_page"] = WorkshopQuery.pageSize
        served["trend_days"] = query.days ?? 7
        served["search_text"] = query.searchText
        served["search_text_target"] = 0
        served["childpublishedfileid"] = query.childOf ?? ""
        served["required_apps_preset"] = 0
        served["admin_view"] = false
        if !query.requiredTags.isEmpty { served["required_tags"] = query.requiredTags }
        // Steam echoes what the address sent.
        if !query.sentExcludedTags.isEmpty { served["excluded_tags"] = query.sentExcludedTags }
        if query.createdFrom != nil || query.createdUntil != nil {
            served["date_range_created"] = ["timestamp_start": query.createdFrom ?? 0, "timestamp_end": query.createdUntil ?? 0]
        }
        return served
    }

    static func resultEntry(_ item: WorkshopBrowseItem) -> [String: Any] {
        let empty: [Any] = []
        var children: [[String: Any]] = []
        for (index, child) in item.children.enumerated() {
            var entry: [String: Any] = [:]
            entry["publishedfileid"] = child
            entry["sortorder"] = index + 1
            entry["file_type"] = 0
            children.append(entry)
        }
        var tags: [[String: Any]] = []
        for tag in item.tags {
            var entry: [String: Any] = [:]
            entry["tag"] = tag
            entry["display_name"] = tag
            tags.append(entry)
        }
        var result: [String: Any] = [:]
        result["publishedfileid"] = item.workshopID
        result["creator"] = item.creator ?? "0"
        result["consumer_appid"] = application
        result["file_type"] = item.fileType
        result["preview_url"] = item.previewURL ?? ""
        result["title"] = item.title
        result["short_description"] = item.shortDescription
        result["workshop_accepted"] = false
        result["flags"] = 0
        result["reactions"] = empty
        result["num_children"] = item.numChildren ?? 0
        result["children"] = children
        result["previews"] = empty
        result["time_created"] = item.timeCreated ?? 0
        result["time_updated"] = item.timeUpdated ?? 0
        result["file_size"] = String(item.fileSize ?? 0)
        result["tags"] = tags
        result["content_descriptorids"] = empty
        result["subscriptions"] = item.subscriptions ?? 0
        result["favorited"] = item.favorited ?? 0
        result["lifetime_subscriptions"] = item.subscriptions ?? 0
        result["lifetime_favorited"] = item.favorited ?? 0
        result["lifetime_playtime_sessions"] = "0"
        result["views"] = item.views ?? 0
        result["num_comments_public"] = item.numComments ?? 0
        result["hcontent_file"] = item.hcontentFile ?? "0"
        result["consumer_shortcutid"] = 0
        result["star_rating"] = Int(item.starRating ?? -1)
        result["total_votes"] = item.totalVotes ?? 0
        result["link_tags"] = empty
        return result
    }

    /// A browse page that answers `query` with `items`.
    ///
    /// - `totalCount`: the number of results of the whole query (default: the items given).
    /// - `served`: the query Steam says it used, when that differs from what was asked (a
    ///   parameter it ignored).
    /// - `dropResultKeys`: keys left out of every result, to show a changed format.
    public static func browsePage(query: WorkshopQuery, items: [WorkshopBrowseItem], totalCount: Int? = nil, served: WorkshopQuery? = nil,
                                  dropResultKeys: [String] = [], eresult: Int = 1) -> String {
        let asked = query.normalized
        let total = totalCount ?? items.count
        let pages = min(WorkshopQuery.maximumPage, max(1, (total + WorkshopQuery.pageSize - 1) / WorkshopQuery.pageSize))
        let echo = serverQuery(served ?? asked)
        var results = items.map { resultEntry($0) }
        for key in dropResultKeys {
            for index in results.indices { results[index][key] = nil }
        }
        var authors: [[String: Any]] = []
        var seen: Set<String> = []
        for item in items {
            guard let creator = item.creator, seen.insert(creator).inserted else { continue }
            var publicData: [String: Any] = [:]
            publicData["steamid"] = creator
            publicData["visibility_state"] = 3
            publicData["profile_state"] = 1
            publicData["persona_name"] = item.authorName ?? ""
            publicData["profile_url"] = ""
            publicData["content_country_restricted"] = false
            var entry: [String: Any] = [:]
            entry["public_data"] = publicData
            entry["private_data"] = [String: Any]()
            authors.append(entry)
        }
        var data: [String: Any] = [:]
        data["eresult"] = eresult
        data["current_page"] = (served ?? asked).normalized.page
        data["total_pages"] = pages
        data["total_count"] = total
        data["results"] = results
        data["next_cursor"] = ""
        data["creator_player_link_details"] = authors
        func state(_ data: Any) -> [String: Any] {
            var state: [String: Any] = [:]
            state["data"] = data
            state["dataUpdateCount"] = 1
            state["dataUpdatedAt"] = 0
            state["error"] = NSNull()
            state["errorUpdateCount"] = 0
            state["errorUpdatedAt"] = 0
            state["fetchFailureCount"] = 0
            state["fetchFailureReason"] = NSNull()
            state["fetchMeta"] = NSNull()
            state["isInvalidated"] = false
            state["status"] = "success"
            state["fetchStatus"] = "idle"
            return state
        }
        var hub: [String: Any] = [:]
        hub["appid"] = application
        hub["name"] = "Wallpaper Engine"
        hub["bIsValidAppHub"] = true
        var hubQuery: [String: Any] = [:]
        hubQuery["state"] = state(hub)
        hubQuery["queryKey"] = ["apphub", application] as [Any]
        hubQuery["queryHash"] = "[\"apphub\"]"
        var browseQuery: [String: Any] = [:]
        browseQuery["state"] = state(data)
        browseQuery["queryKey"] = ["workshop_browse", echo, 1] as [Any]
        browseQuery["queryHash"] = "[\"workshop_browse\"]"
        var queryData: [String: Any] = [:]
        queryData["mutations"] = [Any]()
        queryData["queries"] = [hubQuery, browseQuery]
        var session: [String: Any] = [:]
        session["steamid"] = "0"
        session["bInsideModal"] = false
        var header: [String: Any] = [:]
        header["appHubHeader"] = hub
        var loader: [String: Any] = [:]
        loader["app"] = hub
        loader["savedQuery"] = [String: Any]()
        loader["serverQuery"] = echo
        var numbers: [String: Any] = [:]
        numbers["total"] = total
        loader["workshopNumbers"] = numbers
        var context: [String: Any] = [:]
        context["localizationSettings"] = [String: Any]()
        context["queryData"] = jsonText(queryData)
        context["cookiePrefs"] = [String: Any]()
        var config: [String: Any] = [:]
        config["LANGUAGE"] = "english"
        config["IN_CLIENT"] = false
        var user: [String: Any] = [:]
        user["logged_in"] = false
        user["steamid"] = "0"
        user["accountid"] = 0
        var root: [String: Any] = [:]
        root["route"] = "/workshop/browse"
        root["cdn"] = "cdn.example.invalid"
        root["loaderData"] = [jsonText(session), jsonText(header), jsonText(loader)]
        root["renderContext"] = context
        root["Config"] = config
        root["UserConfig"] = user
        return """
            <!DOCTYPE html>
            <html class=" responsive" lang="en">
            <head>
            <meta http-equiv="Content-Type" content="text/html; charset=UTF-8">
            <title>Steam Workshop::Wallpaper Engine</title>
            </head>
            <body class="responsive_page">
            <div id="application_root"><div class="page_shell">Workshop</div></div>
            <script type="application/json" id="valve-ssr-data" nonce="00000000-0000-0000-0000-000000000000">\(scriptJSON(root))</script>
            </body>
            </html>

            """
    }

    // MARK: The item page

    /// The classic page of one file. The size and the dates are written the way the page writes
    /// them (three decimals; Pacific time to the minute), so a parser reads them back rounded.
    ///
    /// - `descriptionHTML`: the markup of the description block; default: the plain text with
    ///   `<br>` for its line breaks.
    /// - `application`: the application the page says the file belongs to.
    /// - `omit`: pieces to leave out, to show a changed format: "title", "description", "stats",
    ///   "file id", "application".
    public static func itemPage(_ item: WorkshopItemPage, descriptionHTML: String? = nil, application: String = SteamGate.appID, now: Date = Date(),
                                omit: Set<String> = []) -> String {
        let id = item.workshopID
        let title = escape(item.title)
        let description = descriptionHTML ?? escape(item.descriptionText).replacingOccurrences(of: "\n", with: "<br>")
        var html = """
            <!DOCTYPE html>
            <html class=" responsive" lang="en">
            <head>
            <meta http-equiv="Content-Type" content="text/html; charset=UTF-8">
            <title>Steam Workshop::\(title)</title>
            <link rel="image_src" href="\(escape((item.previews.first ?? "") + "?imw=512&ima=fit"))">
            </head>
            <body class="apphub_blue responsive_page">
            <script type="text/javascript">
            \(omit.contains("file id") ? "var searchText = \"\";" : "var publishedfileid = '\(id)';\n var searchText = \"\";")
            </script>
            <div class="breadcrumbs"><a data-panel="{&quot;noFocusRing&quot;:true}" href="https://steamcommunity.com/app/\(application)">Wallpaper Engine</a></div>
            <div id="mainContents">
            <div class="workshopItemDetailsHeader">
              <div class="ratingSection">

            """
        if let stars = item.ratingStars {
            html += "    <div class=\"fileRatingDetails\"><img src=\"https://community.example.steamstatic.com/public/images/sharedfiles/\(stars)-star_large.png?v=2\" /></div>\n"
            html += "    <div class=\"numRatings\">\(grouped(item.ratingCount ?? 0)) ratings</div>\n"
        } else {
            html += "    <div class=\"fileRatingDetails\"><img src=\"https://community.example.steamstatic.com/public/images/sharedfiles/not-yet_large.png?v=2\" /></div>\n    Not enough ratings\n"
        }
        html += "  </div>\n"
        if !omit.contains("title") { html += "  <div class=\"workshopItemTitle\">\(title)</div>\n" }
        html += "  <div style=\"clear:both\"></div>\n</div>\n"

        // Pictures: one picture stands alone; several stand in a strip with a list of full ones.
        if item.previews.count == 1, let only = item.previews.first {
            html += """
                <div class="workshopItemPreviewImageEnlargeableContainer ">
                 <a data-panel="{&quot;focusable&quot;:false}" onclick="ShowEnlargedImagePreview( '\(only)?imw=5000&imh=5000&ima=fit' );"><img id="previewImage" class="workshopItemPreviewImageEnlargeable" src="\(only)?imw=637&imh=358&ima=fit&impolicy=Letterbox&imcolor=%23000000&letterbox=true"/></a>
                 <script type="text/javascript">
                 var rgFullScreenshotURLs = [
                 ];
                 </script>
                </div>

                """
        } else if let main = item.previews.first {
            let entries = item.previews.enumerated().map { " { 'previewid' : '\($0.offset)', 'url': '\($0.element)?imw=5000&imh=5000&ima=fit&impolicy=Letterbox&imcolor=%23000000&letterbox=false' }," }
            html += """
                <div class="highlight_ctn">
                 <script type="text/javascript">
                 var rgFullScreenshotURLs = [
                \(entries.joined(separator: "\n"))
                 ];
                 </script>
                 <div id="highlight_strip"><div class="highlight_strip_item highlight_strip_screenshot" id="thumb_screenshot_0" ><img src="\(main)?imw=116&imh=65&ima=fit"></div></div>
                </div>
                <div class="col_right responsive_local_menu">
                 <div class="workshopItemPreviewImageMain">
                  <a onclick="ShowEnlargedImagePreview( '\(main)?imw=5000&imh=5000&ima=fit' );"><img id="previewImageMain" class="workshopItemPreviewImageMain" src="\(main)?imw=268&imh=268&ima=fit&impolicy=Letterbox&imcolor=%23000000&letterbox=true"/></a>
                 </div>
                </div>

                """
        }

        // Tags by group.
        html += "<div class=\"rightDetailsBlock\">\n"
        for group in item.tagGroups {
            let links = group.tags.map { tag in
                "<a href=\"https://steamcommunity.com/workshop/browse/?appid=\(application)&browsesort=toprated&section=readytouseitems&requiredtags%5B%5D=\(WorkshopQuery.encode(tag))\">\(escape(tag))</a>"
            }
            html += "<div data-panel=\"{&quot;type&quot;:&quot;PanelGroup&quot;}\" class=\"workshopTags\"><span class=\"workshopTagsTitle\">\(escape(group.name)):&nbsp;</span>\(links.joined(separator: ", "))</div>"
        }
        html += "\n</div>\n"

        if !omit.contains("stats") {
            var labels = ["File Size ", "Posted "]
            var values = [sizeText(item.fileSize ?? 0), dateText(item.timeCreated ?? 0, now: now)]
            if let updated = item.timeUpdated {
                labels.append("Updated ")
                values.append(dateText(updated, now: now))
            }
            html += "<div class=\"rightDetailsBlock\">\n <div class=\"detailsStatsContainerLeft\">\n"
            for label in labels { html += "  <div class=\"detailsStatLeft\">\(label)</div>\n" }
            html += " </div>\n <div class=\"detailsStatsContainerRight\">\n"
            for value in values { html += "  <div class=\"detailsStatRight\">\(value)</div>\n" }
            html += " </div>\n</div>\n"
        }

        html += "<div id=\"sharedfiles_content_ctn\"\(omit.contains("application") ? "" : " data-miniprofile-appid=\"\(application)\"")>\n<div id=\"rightContents\" class=\"responsive_local_menu\">\n<div class=\"sidebar\">\n"
        if !item.requiredItems.isEmpty {
            html += " <div class=\"panel\">\n  <div class=\"rightSectionTopTitle condensed\">Required items</div>\n"
            html += "  <div class=\"rightSectionMinorText\">This item requires all of the following other items</div>\n  <div class=\"requiredItemsContainer\" id=\"RequiredItems\">\n"
            for required in item.requiredItems {
                html += "   <a href=\"https://steamcommunity.com/workshop/filedetails/?id=\(required.workshopID)\" target=\"_blank\" data-subscribed=\"0\">\n    <div class=\"requiredItem\">\n     \(escape(required.title)) </div>\n   </a>\n"
            }
            html += "  </div>\n </div>\n"
        }
        if let author = item.author {
            let account = author.steamID.flatMap { Int64($0) }.map { $0 - WorkshopItemPageParser.steamIDBase } ?? 0
            html += """
                 <div class="panel">
                 <div class="rightSectionTopTitle condensed">Created by</div>
                 <div class="rightDetailsBlock">
                  <div class="creatorsBlock">
                   <div data-panel="{&quot;flow-children&quot;:&quot;column&quot;}" class="friendBlock persona offline" data-miniprofile="\(account)" >
                    <a class="friendBlockLinkOverlay" href="https://steamcommunity.com/\(escape(author.profilePath ?? "profiles/\(author.steamID ?? "0")"))"></a>
                    <div class="playerAvatar offline"><img src="https://avatars.example.steamstatic.com/0000_medium.jpg"></div>
                    <div class="friendBlockContent">
                     \(escape(author.name))<br>
                     <span class="friendSmallText">Offline</span>
                    </div>
                   </div>
                  </div>
                 </div>
                 </div>

                """
        }
        if let collections = item.collectionCount {
            html += " <div class=\"panel\">\n  <div class=\"parentCollectionsNumOthers\">See all <a href=\"https://steamcommunity.com/workshop/browse/?browsesort=toprated&section=collections&appid=\(application)&childpublishedfileid=\(id)\">\(grouped(collections)) collections</a> (some may be hidden)</div>\n </div>\n"
        }
        if let dependants = item.dependantCount {
            html += " <div class=\"panel\">\n  <div class=\"parentCollectionsNumOthers\">See all <a href=\"https://steamcommunity.com/workshop/browse/?browsesort=trend&section=readytouseitems&appid=\(application)&childpublishedfileid=\(id)\">\(grouped(dependants)) items</a> that depend on this item (some may be hidden)</div>\n </div>\n"
        }
        html += """
             <div class="panel">
              <table class="stats_table">
               <tr>
                <td>\(grouped(item.visitors ?? 0))</td>
                <td>Unique Visitors</td>
               </tr>
               <tr>
                <td>\(grouped(item.subscribers ?? 0))</td>
                <td>Current Subscribers</td>
               </tr>
               <tr>
                <td>\(grouped(item.favorites ?? 0))</td>
                <td>Current Favorites</td>
               </tr>
              </table>
             </div>
            </div>
            </div>
            <div id="profileBlock" class="clearfix">
             <div class="game_area_purchase_game">
              <h1><span>Subscribe to download</span><br>\(title)</h1>
              <div>
               <a onclick="SubscribeItem( '\(omit.contains("file id") ? "" : id)'\(omit.contains("application") ? "" : ", '\(application)'") );" id="SubscribeItemBtn" class="btn_green_white_innerfade btn_border_2px btn_medium ">
                <span class="subscribeText"><div id="SubscribeItemOptionAdd" class="subscribeOption subscribe selected">Subscribe</div></span>
               </a>
              </div>
             </div>

            """
        if !omit.contains("description") {
            html += " <div class=\"workshopItemDescriptionTitle\">Description</div>\n <div class=\"workshopItemDescription\" id=\"highlightContent\">\(description)</div>\n"
        }
        if let comments = item.commentCount {
            html += " <div class=\"commentthread_header\"><span class=\"ellipsis commentthread_count_label\"><span id=\"commentthread_PublishedFile_Public_0_\(id)_totalcount\">\(grouped(comments))</span> Comments </span></div>\n"
        }
        html += "</div>\n</div>\n</div>\n</body>\n</html>\n"
        return html
    }

    /// Steam's own error page (a removed or hidden file, an unknown id).
    public static func errorPage(message: String = "There was a problem accessing the item. Please try again.") -> String {
        """
        <!DOCTYPE html>
        <html class=" responsive" lang="en">
        <head>
        <title>Steam Community :: Error</title>
        </head>
        <body class="responsive_page">
        <div class="error_ctn">
         <div id="message">
          <h1>Sorry!</h1>
          <h3>\(escape(message))</h3>
         </div>
        </div>
        </body>
        </html>

        """
    }

    // MARK: An author's page

    /// One page of an author's files. `omit`: "header", "paging", "titles", to show a changed format.
    public static func authorPage(_ page: WorkshopAuthorPage, omit: Set<String> = []) -> String {
        let profile = "https://steamcommunity.com/" + page.profilePath
        let first = (max(1, page.page) - 1) * WorkshopQuery.pageSize + 1
        var html = """
            <!DOCTYPE html>
            <html class=" responsive" lang="en">
            <head>
            <title>Steam Community :: \(escape(page.authorName)) :: Workshop Items</title>
            </head>
            <body class="responsive_page">
            <div id="HeaderUserInfo">
             <div id="HeaderUserBreadcrumbs">

            """
        if !omit.contains("header") {
            html += "  <span id=\"HeaderUserInfoName\">\n   <a href=\"\(escape(profile))\">\(escape(page.authorName))</a>\n  </span>\n"
        }
        html += "  <span class=\"separatorArrows\">&raquo;</span>\n  <span class=\"HeaderUserInfoSection\"><a href=\"\(escape(profile))/myworkshopfiles/\">Workshop Items</a></span>\n </div>\n</div>\n<div id=\"leftContents\">\n"
        if !page.items.isEmpty {
            if !omit.contains("paging") {
                html += " <div class=\"workshopBrowsePaging\">\n  <div class=\"workshopBrowsePagingInfo\">Showing \(grouped(Int64(first)))-\(grouped(Int64(first + page.items.count - 1))) of \(grouped(Int64(page.totalCount))) entries</div>\n"
                html += "  <div class=\"workshopBrowsePagingControls\"><span class=\"pagebtn disabled\">&lt;</span><span class=\"page_current\">\(page.page)</span></div>\n </div>\n"
            }
            html += " <div class=\"workshopBrowseItems\">"
            for item in page.items {
                let rating = item.stars.map { "\($0)-star.png" } ?? "not-yet.png"
                var hover: [String: Any] = [:]
                hover["id"] = item.workshopID
                hover["title"] = item.title
                hover["description"] = item.shortDescription
                hover["user_subscribed"] = false
                hover["user_favorited"] = false
                hover["played"] = false
                hover["appid"] = application
                html += """
                     <div data-panel="{&quot;type&quot;:&quot;PanelGroup&quot;}" class="workshopItem">
                      <a href="https://steamcommunity.com/sharedfiles/filedetails/?id=\(item.workshopID)" class="ugc" data-appid="\(SteamGate.appID)" data-publishedfileid="\(item.workshopID)">
                       <div id="sharedfile_\(item.workshopID)" class="workshopItemPreviewHolder ">
                        <img class="workshopItemPreviewImage " src="\(item.previewURL.map { WorkshopCatalog.thumbnailAddress($0) } ?? "")">
                       </div>
                      </a>
                      <img class="fileRating" src="https://community.example.steamstatic.com/public/images/sharedfiles/\(rating)?v=2" />
                      <a data-panel="{&quot;focusable&quot;:false}" href="https://steamcommunity.com/sharedfiles/filedetails/?id=\(item.workshopID)" class="item_link">\(omit.contains("titles") ? "" : "<div class=\"workshopItemTitle ellipsis\">\(escape(item.title))</div>")</a>
                      <div class="workshopItemApp">Wallpaper Engine</div>
                      <div style="clear: both"></div>
                     </div>
                     <script>
                      SharedFileBindMouseHover( "sharedfile_\(item.workshopID)", false, \(jsonText(hover).replacingOccurrences(of: "</", with: "<\\/")) );
                     </script>

                    """
            }
            html += " </div>\n"
        }
        html += "</div>\n</body>\n</html>\n"
        return html
    }

    // MARK: The keyless API

    /// A reply of `GetCollectionDetails` for one collection (the shape seen live on 2026-12-08):
    /// `{response: {result, resultcount, collectiondetails: [{publishedfileid, result, children:
    /// [{publishedfileid, sortorder, filetype}]}]}}`; `filetype` 2 marks a nested collection.
    public static func collectionDetailsReply(collectionID: String, children: [(id: String, nested: Bool)], result: Int = 1) -> String {
        var entries: [[String: Any]] = []
        for (index, child) in children.enumerated() {
            var entry: [String: Any] = [:]
            entry["publishedfileid"] = child.id
            entry["sortorder"] = index + 1
            entry["filetype"] = child.nested ? 2 : 0
            entries.append(entry)
        }
        var detail: [String: Any] = [:]
        detail["publishedfileid"] = collectionID
        detail["result"] = result
        if result == 1 { detail["children"] = entries }
        var response: [String: Any] = [:]
        response["result"] = 1
        response["resultcount"] = 1
        response["collectiondetails"] = [detail]
        var reply: [String: Any] = [:]
        reply["response"] = response
        return jsonText(reply)
    }

    /// A reply of `GetPublishedFileDetails`: result 1 with the record's values, or the bare
    /// result for anything else (9: removed or hidden).
    public static func fileDetailsReply(_ records: [WorkshopFileDetails]) -> String {
        var entries: [[String: Any]] = []
        for record in records {
            var entry: [String: Any] = [:]
            entry["publishedfileid"] = record.workshopID
            entry["result"] = record.result
            guard record.result == 1 else {
                entries.append(entry)
                continue
            }
            entry["creator"] = record.creator ?? "0"
            entry["creator_app_id"] = record.creatorAppID ?? application
            entry["consumer_app_id"] = record.consumerAppID ?? application
            entry["filename"] = ""
            entry["file_size"] = String(record.fileSize ?? 0)
            entry["file_url"] = ""
            entry["hcontent_file"] = record.hcontentFile ?? "0"
            entry["preview_url"] = record.previewURL ?? ""
            entry["hcontent_preview"] = "0"
            entry["title"] = record.title ?? ""
            entry["description"] = record.description ?? ""
            entry["time_created"] = record.timeCreated ?? 0
            entry["time_updated"] = record.timeUpdated ?? 0
            entry["visibility"] = record.visibility ?? 0
            entry["banned"] = record.banned ? 1 : 0
            entry["ban_reason"] = ""
            entry["subscriptions"] = record.subscriptions ?? 0
            entry["favorited"] = record.favorited ?? 0
            entry["lifetime_subscriptions"] = record.subscriptions ?? 0
            entry["lifetime_favorited"] = record.favorited ?? 0
            entry["views"] = record.views ?? 0
            var tags: [[String: Any]] = []
            for tag in record.tags {
                var tagEntry: [String: Any] = [:]
                tagEntry["tag"] = tag
                tags.append(tagEntry)
            }
            entry["tags"] = tags
            entries.append(entry)
        }
        var response: [String: Any] = [:]
        response["result"] = 1
        response["resultcount"] = entries.count
        response["publishedfiledetails"] = entries
        var reply: [String: Any] = [:]
        reply["response"] = response
        return jsonText(reply)
    }
}
