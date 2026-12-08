import Foundation

/// A small tolerant HTML tokenizer: tags with their attributes, text between them, and the raw
/// text of `<script>` elements. It builds no tree and runs no script. It is enough to pick ids
/// and titles out of a saved Steam Community page.
enum HTMLScanner {
    enum Token {
        case open(name: String, attributes: [String: String])
        case close(name: String)
        case text(String)
        case script(String)
    }

    static let maximumBytes = 64 * 1024 * 1024

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = Substring(text)
        while let ampersand = rest.firstIndex(of: "&") {
            result += rest[rest.startIndex..<ampersand]
            let after = rest[rest.index(after: ampersand)...]
            guard let semicolon = after.firstIndex(of: ";"), after.distance(from: after.startIndex, to: semicolon) <= 10 else {
                result += "&"
                rest = after
                continue
            }
            let name = after[after.startIndex..<semicolon]
            var replacement: String?
            switch name.lowercased() {
            case "amp": replacement = "&"
            case "lt": replacement = "<"
            case "gt": replacement = ">"
            case "quot": replacement = "\""
            case "apos": replacement = "'"
            case "nbsp": replacement = " "
            default:
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    if let value = UInt32(name.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(value) { replacement = String(scalar) }
                } else if name.hasPrefix("#") {
                    if let value = UInt32(name.dropFirst(1)), let scalar = Unicode.Scalar(value) { replacement = String(scalar) }
                }
            }
            if let replacement {
                result += replacement
                rest = after[after.index(after: semicolon)...]
            } else {
                result += "&"
                rest = after
            }
        }
        result += rest
        return result
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C }
    private static func isLetter(_ byte: UInt8) -> Bool { (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) }

    private static func find(_ needle: [UInt8], in bytes: [UInt8], from start: Int, ignoringCase: Bool = false) -> Int? {
        guard !needle.isEmpty, bytes.count >= needle.count, start <= bytes.count - needle.count else { return nil }
        var index = start
        let last = bytes.count - needle.count
        while index <= last {
            var matches = true
            for offset in 0..<needle.count {
                var byte = bytes[index + offset]
                if ignoringCase, byte >= 0x41, byte <= 0x5A { byte += 0x20 }
                if byte != needle[offset] {
                    matches = false
                    break
                }
            }
            if matches { return index }
            index += 1
        }
        return nil
    }

    static func scan(_ html: String, _ body: (Token) -> Void) {
        let bytes = Array(html.utf8)
        let count = bytes.count
        var position = 0
        var textStart = 0

        func flushText(upTo end: Int) {
            if end > textStart { body(.text(String(decoding: bytes[textStart..<end], as: UTF8.self))) }
        }

        while position < count {
            guard bytes[position] == 0x3C else {
                position += 1
                continue
            }
            let tagStart = position
            guard position + 1 < count else { break }
            let next = bytes[position + 1]
            if next == 0x21 || next == 0x3F {
                flushText(upTo: tagStart)
                if position + 3 < count, bytes[position + 2] == 0x2D, bytes[position + 3] == 0x2D {
                    position = find(Array("-->".utf8), in: bytes, from: position + 4).map { $0 + 3 } ?? count
                } else {
                    position = find([0x3E], in: bytes, from: position + 1).map { $0 + 1 } ?? count
                }
                textStart = position
                continue
            }
            if next == 0x2F {
                var cursor = position + 2
                let nameStart = cursor
                while cursor < count, !isSpace(bytes[cursor]), bytes[cursor] != 0x3E { cursor += 1 }
                guard cursor > nameStart, isLetter(bytes[nameStart]) else {
                    position += 1
                    continue
                }
                flushText(upTo: tagStart)
                let name = String(decoding: bytes[nameStart..<cursor], as: UTF8.self).lowercased()
                position = find([0x3E], in: bytes, from: cursor).map { $0 + 1 } ?? count
                textStart = position
                body(.close(name: name))
                continue
            }
            guard isLetter(next) else {
                position += 1
                continue
            }
            flushText(upTo: tagStart)
            var cursor = position + 1
            let nameStart = cursor
            while cursor < count, !isSpace(bytes[cursor]), bytes[cursor] != 0x3E, bytes[cursor] != 0x2F { cursor += 1 }
            let name = String(decoding: bytes[nameStart..<cursor], as: UTF8.self).lowercased()
            var attributes: [String: String] = [:]
            while cursor < count {
                while cursor < count, isSpace(bytes[cursor]) || bytes[cursor] == 0x2F { cursor += 1 }
                guard cursor < count, bytes[cursor] != 0x3E else { break }
                let attributeStart = cursor
                while cursor < count, !isSpace(bytes[cursor]), bytes[cursor] != 0x3D, bytes[cursor] != 0x3E, bytes[cursor] != 0x2F { cursor += 1 }
                let attributeName = String(decoding: bytes[attributeStart..<cursor], as: UTF8.self).lowercased()
                while cursor < count, isSpace(bytes[cursor]) { cursor += 1 }
                var value = ""
                if cursor < count, bytes[cursor] == 0x3D {
                    cursor += 1
                    while cursor < count, isSpace(bytes[cursor]) { cursor += 1 }
                    if cursor < count, bytes[cursor] == 0x22 || bytes[cursor] == 0x27 {
                        let quote = bytes[cursor]
                        cursor += 1
                        let valueStart = cursor
                        while cursor < count, bytes[cursor] != quote { cursor += 1 }
                        value = String(decoding: bytes[valueStart..<cursor], as: UTF8.self)
                        if cursor < count { cursor += 1 }
                    } else {
                        let valueStart = cursor
                        while cursor < count, !isSpace(bytes[cursor]), bytes[cursor] != 0x3E { cursor += 1 }
                        value = String(decoding: bytes[valueStart..<cursor], as: UTF8.self)
                    }
                }
                if !attributeName.isEmpty, attributes[attributeName] == nil {
                    attributes[attributeName] = decodeEntities(value)
                }
            }
            position = cursor < count ? cursor + 1 : count
            textStart = position
            body(.open(name: name, attributes: attributes))
            if name == "script" || name == "style" {
                let closing = Array("</\(name)".utf8)
                let end = find(closing, in: bytes, from: position, ignoringCase: true) ?? count
                if name == "script", end > position {
                    body(.script(String(decoding: bytes[position..<end], as: UTF8.self)))
                }
                position = end
                textStart = end
            }
        }
        flushText(upTo: count)
    }
}

/// What a saved Steam Community page holds.
public struct SavedPage: Sendable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case subscriptions, favourites, ownFiles, collection
        /// A grid of Workshop items whose list could not be told from the page.
        case unknownList
        /// The sign-in page of Steam: the page was saved without being signed in.
        case signIn
    }

    public var kind: Kind
    /// In the order of the page.
    public var entries: [WantedEntry]
    /// "Showing 1-30 of 299 entries": the last number; for a collection the count beside "Items".
    public var declaredTotal: Int?
    public var rangeFirst: Int?
    public var rangeLast: Int?
    public var page: Int?
    public var perPage: Int?
    public var collectionID: String?
    public var collectionTitle: String?
    /// The address the page was saved from; only a web archive carries it. The query is kept
    /// (list, page number), the profile part of the path is dropped.
    public var sourceQuery: [String: String]
    public var notes: [String]
}

/// Reads the sources the owner can produce: saved pages (Safari "Page Source" and "Web Archive")
/// and plain text files of ids or addresses.
public enum WantedSource {
    public static let maximumFileBytes = 64 * 1024 * 1024

    public enum Format: String, Sendable { case html, webArchive, text }

    public struct Parsed: Sendable, Equatable {
        public var format: Format
        /// Set for the two page formats.
        public var page: SavedPage?
        /// In the order of the file.
        public var entries: [WantedEntry]
        /// Lines of a text file that hold no id, as "line N: text".
        public var rejectedLines: [String]
    }

    public static func read(_ url: URL) throws -> Parsed {
        var info = stat()
        guard stat(url.path, &info) == 0 else { throw PathTools.posixError("cannot read", url.path) }
        guard (info.st_mode & S_IFMT) == S_IFREG else { throw LibraryError.invalid("\(url.path) is not a file") }
        guard Int(info.st_size) <= maximumFileBytes else {
            throw LibraryError.invalid("\(url.path) is larger than \(maximumFileBytes) bytes")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw LibraryError.io("cannot read \(url.path): \(error.localizedDescription)")
        }
        return try parse(data)
    }

    public static func parse(_ data: Data) throws -> Parsed {
        if data.starts(with: Array("bplist".utf8)) || looksLikeXMLArchive(data) {
            let archive = try mainResource(ofWebArchive: data)
            var page = parsePage(html: archive.html)
            if let address = archive.address { applyAddress(address, to: &page) }
            return Parsed(format: .webArchive, page: page, entries: page.entries, rejectedLines: [])
        }
        let text = decodeText(data)
        if looksLikeHTML(text) {
            let page = parsePage(html: text)
            return Parsed(format: .html, page: page, entries: page.entries, rejectedLines: [])
        }
        let list = parseText(text)
        return Parsed(format: .text, page: nil, entries: list.entries, rejectedLines: list.rejected)
    }

    static func decodeText(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            if let text = String(data: data, encoding: .utf16) { return text }
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func looksLikeXMLArchive(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(1024), as: UTF8.self)
        return head.contains("<plist") && String(decoding: data.prefix(64 * 1024), as: UTF8.self).contains("WebMainResource")
    }

    static func looksLikeHTML(_ text: String) -> Bool {
        let head = text.prefix(4096).lowercased()
        return head.contains("<!doctype") || head.contains("<html") || head.contains("<head") || head.contains("<div") || head.contains("<body")
    }

    // MARK: Web archive

    /// The main resource of a Safari web archive (a property list, binary or XML): its HTML and
    /// the address it was loaded from. Sub-resources (images, scripts, frames) are not looked at.
    static func mainResource(ofWebArchive data: Data) throws -> (html: String, address: String?) {
        let plist: Any
        do {
            plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw LibraryError.invalid("the web archive is not a readable property list: \(error.localizedDescription)")
        }
        guard let root = plist as? [String: Any], let main = root["WebMainResource"] as? [String: Any],
              let body = main["WebResourceData"] as? Data else {
            throw LibraryError.invalid("the web archive has no main resource")
        }
        let encoding = (main["WebResourceTextEncodingName"] as? String)?.lowercased() ?? "utf-8"
        let html: String
        if encoding.contains("utf-16"), let text = String(data: body, encoding: .utf16) {
            html = text
        } else {
            html = decodeText(body)
        }
        return (html, main["WebResourceURL"] as? String)
    }

    static func query(ofAddress address: String) -> [String: String] {
        guard let components = URLComponents(string: address) else { return [:] }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] { query[item.name.lowercased()] = item.value ?? "" }
        return query
    }

    static func applyAddress(_ address: String, to page: inout SavedPage) {
        let parameters = query(ofAddress: address)
        for (name, value) in parameters where page.sourceQuery[name] == nil { page.sourceQuery[name] = value }
        refineKind(of: &page)
        if page.kind == .collection, page.collectionID == nil, let id = parameters["id"].flatMap({ WorkshopID.normalize($0) }) {
            page.collectionID = id
        }
    }

    // MARK: Pages

    /// The numbers in a text such as "Showing 1-30 of 1,052 entries" or "1–30 из 299". A group
    /// of three digits after a comma, a dot or a space continues the number before it.
    static func numbers(in text: String) -> [Int] {
        var numbers: [Int] = []
        let scalars = Array(text.unicodeScalars)
        var index = 0
        func isDigit(_ position: Int) -> Bool { position < scalars.count && scalars[position].value >= 0x30 && scalars[position].value <= 0x39 }
        while index < scalars.count {
            guard isDigit(index) else {
                index += 1
                continue
            }
            var digits = ""
            while isDigit(index) {
                digits.unicodeScalars.append(scalars[index])
                index += 1
            }
            if digits.count <= 3 {
                // A separator followed by exactly three digits continues the number ("1,052").
                while index < scalars.count, digits.count < 15,
                      [0x2C, 0x2E, 0x20, 0xA0, 0x202F].contains(scalars[index].value),
                      isDigit(index + 1), isDigit(index + 2), isDigit(index + 3), !isDigit(index + 4) {
                    for offset in 1...3 { digits.unicodeScalars.append(scalars[index + offset]) }
                    index += 4
                }
            }
            if let value = Int(digits) { numbers.append(value) }
        }
        return numbers
    }

    /// The object literal that follows `marker` in a script, as JSON data.
    static func jsonObject(after marker: String, in script: String, from start: String.Index) -> (object: [String: Any], end: String.Index)? {
        var searchFrom = start
        if !marker.isEmpty {
            guard let markerRange = script.range(of: marker, range: start..<script.endIndex) else { return nil }
            searchFrom = markerRange.upperBound
        }
        guard let open = script[searchFrom...].firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = open
        while index < script.endIndex {
            let character = script[index]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    let end = script.index(after: index)
                    guard let data = String(script[open..<end]).data(using: .utf8),
                          let object = BoundedJSON.object(data) else { return nil }
                    return (object, end)
                }
            }
            index = script.index(after: index)
        }
        return nil
    }

    static func fileDetailsID(inLink href: String) -> String? {
        guard href.contains("filedetails") else { return nil }
        return WorkshopID.digits(after: "id=", in: href, boundaryBefore: true)
    }

    static func refineKind(of page: inout SavedPage) {
        guard page.kind != .collection, page.kind != .signIn else { return }
        switch page.sourceQuery["browsefilter"]?.lowercased() {
        case "mysubscriptions": page.kind = .subscriptions
        case "myfavorites": page.kind = .favourites
        case "myfiles": page.kind = .ownFiles
        default: break
        }
        if let number = page.sourceQuery["p"].flatMap({ Int($0) }), number > 0 { page.page = number }
        if let size = page.sourceQuery["numperpage"].flatMap({ Int($0) }), size > 0 { page.perPage = size }
    }

    /// Picks the Workshop items out of a saved page of subscriptions, favourites, own files or of
    /// a collection.
    ///
    /// The layouts (checked on public pages on 2026-11-18, except the subscriptions page, which
    /// needs a sign-in and follows the description in `docs/03-library-recovery.md`):
    /// - collection: `<div id="sharedfile_<id>" class="collectionItem">`;
    /// - favourites and own files: `<a class="ugc" data-publishedfileid="<id>">`;
    /// - subscriptions: `<div class="workshopItemSubscription" id="Subscription<id>">`, or the
    ///   first link to `…/filedetails/?id=<id>` inside such a block.
    /// When none of them is found, the item links of the page are taken and a note says so.
    public static func parsePage(html: String) -> SavedPage {
        var page = SavedPage(kind: .unknownList, entries: [], declaredTotal: nil, rangeFirst: nil, rangeLast: nil, page: nil, perPage: nil,
                             collectionID: nil, collectionTitle: nil, sourceQuery: [:], notes: [])
        // Ids in page order without repeats; the set keeps a large page linear.
        struct OrderedIDs {
            var ids: [String] = []
            var seen: Set<String> = []
            var isEmpty: Bool { ids.isEmpty }
            mutating func add(_ id: String) { if seen.insert(id).inserted { ids.append(id) } }
        }
        var collectionIDs = OrderedIDs()
        var subscriptionIDs = OrderedIDs()
        var gridIDs = OrderedIDs()
        var hoverIDs = OrderedIDs()
        var linkIDs = OrderedIDs()
        var titles: [String: String] = [:]
        var hoverTitles: [String: String] = [:]
        var otherApps = 0

        var pendingSubscription = false
        var lastItem: String?
        enum Capture { case title(String?), paging, childCount, documentTitle }
        var capture: Capture?
        var captureTag = ""
        var captured = ""
        var pagingText: String?
        var childCountText: String?
        var documentTitle = ""
        var sawLoginMarker = false

        func add(_ id: String, to list: inout OrderedIDs) {
            list.add(id)
            lastItem = id
        }

        HTMLScanner.scan(html) { token in
            switch token {
            case .open(let name, let attributes):
                let classes = Set((attributes["class"] ?? "").split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init))
                if classes.contains("collectionItem"), let id = attributes["id"], id.hasPrefix("sharedfile_"),
                   let normal = WorkshopID.normalize(String(id.dropFirst("sharedfile_".count))) {
                    add(normal, to: &collectionIDs)
                } else if classes.contains("workshopItemSubscription") {
                    if let id = attributes["id"], id.hasPrefix("Subscription"), let normal = WorkshopID.normalize(String(id.dropFirst("Subscription".count))) {
                        add(normal, to: &subscriptionIDs)
                        pendingSubscription = false
                    } else {
                        pendingSubscription = true
                    }
                }
                if name == "a" {
                    let href = attributes["href"] ?? ""
                    if classes.contains("ugc"), let id = attributes["data-publishedfileid"].flatMap({ WorkshopID.normalize($0) }) {
                        if let app = attributes["data-appid"], app != SteamGate.appID {
                            otherApps += 1
                        } else {
                            add(id, to: &gridIDs)
                        }
                    } else if let id = fileDetailsID(inLink: href) {
                        if pendingSubscription {
                            add(id, to: &subscriptionIDs)
                            pendingSubscription = false
                        }
                        linkIDs.add(id)
                    }
                }
                if attributes["data-featuretarget"] == "login" || classes.contains("newlogindialog_LoginForm") { sawLoginMarker = true }
                if capture == nil {
                    if classes.contains("workshopItemTitle") {
                        capture = .title(lastItem)
                        captureTag = name
                        captured = ""
                    } else if classes.contains("workshopBrowsePagingInfo"), pagingText == nil {
                        capture = .paging
                        captureTag = name
                        captured = ""
                    } else if classes.contains("childCount"), childCountText == nil {
                        capture = .childCount
                        captureTag = name
                        captured = ""
                    } else if name == "title", documentTitle.isEmpty {
                        capture = .documentTitle
                        captureTag = name
                        captured = ""
                    }
                }
            case .text(let text):
                if capture != nil, captured.utf8.count < 4096 { captured += text }
            case .close(let name):
                guard let active = capture, name == captureTag else { break }
                let text = HTMLScanner.decodeEntities(captured).trimmingCharacters(in: .whitespacesAndNewlines)
                switch active {
                case .title(let id):
                    if let id {
                        if titles[id] == nil, !text.isEmpty { titles[id] = text }
                    } else if page.collectionTitle == nil, !text.isEmpty {
                        page.collectionTitle = text
                    }
                case .paging: pagingText = text
                case .childCount: childCountText = text
                case .documentTitle: documentTitle = text
                }
                capture = nil
            case .script(let script):
                var searchStart = script.startIndex
                while let call = script.range(of: "SharedFileBindMouseHover(", range: searchStart..<script.endIndex) {
                    guard let found = jsonObject(after: "", in: script, from: call.upperBound) else { break }
                    if let id = WorkshopClient.string(found.object["id"]).flatMap({ WorkshopID.normalize($0) }) {
                        hoverIDs.add(id)
                        if let title = found.object["title"] as? String, !title.isEmpty { hoverTitles[id] = title }
                    }
                    searchStart = found.end
                }
                if let parameters = jsonObject(after: "var paramsGET =", in: script, from: script.startIndex) {
                    for (name, value) in parameters.object {
                        if let text = WorkshopClient.string(value) { page.sourceQuery[name.lowercased()] = text }
                    }
                }
                if page.collectionID == nil, let range = script.range(of: "var publishedfileid = '") {
                    let digits = script[range.upperBound...].prefix(while: { $0.isASCII && $0.isNumber })
                    page.collectionID = WorkshopID.normalize(String(digits))
                }
            }
        }

        let ids: [String]
        if !collectionIDs.isEmpty {
            page.kind = .collection
            ids = collectionIDs.ids
        } else if !subscriptionIDs.isEmpty {
            page.kind = .subscriptions
            ids = subscriptionIDs.ids
        } else if !gridIDs.isEmpty {
            ids = gridIDs.ids
        } else if !hoverIDs.isEmpty {
            ids = hoverIDs.ids
            page.notes.append("the page layout was not recognised; the ids were taken from the item scripts of the page")
        } else {
            ids = linkIDs.ids.filter { $0 != page.collectionID }
            if !ids.isEmpty {
                page.notes.append("the page layout was not recognised; the ids were taken from every item link of the page")
            }
        }
        if page.kind != .collection {
            page.collectionID = nil
            page.collectionTitle = nil
        }
        refineKind(of: &page)
        if otherApps > 0 { page.notes.append("\(otherApps) items of other applications were left out") }
        page.entries = ids.map { WantedEntry(workshopID: $0, title: hoverTitles[$0] ?? titles[$0]) }

        if let pagingText {
            let found = numbers(in: pagingText)
            if found.count >= 3 {
                page.rangeFirst = found[0]
                page.rangeLast = found[1]
                page.declaredTotal = found[found.count - 1]
            } else if found.count == 1 {
                page.declaredTotal = found[0]
            }
        }
        if page.kind == .collection, let childCountText, let count = numbers(in: childCountText).first {
            page.declaredTotal = count
        }
        if page.page == nil, let first = page.rangeFirst, let size = page.perPage, size > 0, first >= 1 {
            page.page = (first - 1) / size + 1
        }
        if ids.isEmpty {
            let lowerTitle = documentTitle.lowercased()
            if sawLoginMarker || lowerTitle.contains("sign in") || lowerTitle.contains("вход") || html.contains("login/home") && !html.contains("workshopBrowseItems") {
                page.kind = .signIn
            }
        }
        return page
    }

    // MARK: Text lists

    /// One id or address per line; several ids on a line may be separated by spaces, commas or
    /// semicolons. Lines that start with `#` or `//` and empty lines are skipped.
    public static func parseText(_ text: String) -> (entries: [WantedEntry], rejected: [String]) {
        var entries: [WantedEntry] = []
        var seen: Set<String> = []
        var rejected: [String] = []
        var lineNumber = 0
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) {
            lineNumber += 1
            let line = rawLine.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            var found: [String] = []
            if let id = WorkshopID.fromAddressOrID(line) {
                found = [id]
            } else {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," || $0 == ";" }).map(String.init)
                let ids = parts.compactMap { WorkshopID.fromAddressOrID($0) }
                if ids.count == parts.count { found = ids }
            }
            if found.isEmpty {
                if rejected.count < 50 { rejected.append("line \(lineNumber): \(line.prefix(80))") }
                continue
            }
            for id in found where seen.insert(id).inserted { entries.append(WantedEntry(workshopID: id)) }
        }
        return (entries, rejected)
    }
}

/// Several saved pages of one list, put together in page order.
public struct WantedPageSet: Sendable, Equatable {
    public var kind: SavedPage.Kind
    public var entries: [WantedEntry]
    public var declaredTotal: Int?
    public var collectionID: String?
    public var collectionTitle: String?
    /// Page numbers that the total calls for and that are not among the files.
    public var missingPages: [Int]
    public var notes: [String]

    /// True when the pages say how many entries the list has and exactly that many were found.
    public var isComplete: Bool? {
        guard let declaredTotal else { return nil }
        return entries.count == declaredTotal && missingPages.isEmpty
    }

    /// Joins pages. Pages that carry a page number are put in that order; pages without one keep
    /// the order in which they were given (the caller sorts the file names).
    public static func combine(_ pages: [(name: String, page: SavedPage)]) throws -> WantedPageSet {
        guard let first = pages.first else { throw LibraryError.invalid("no pages were given") }
        for entry in pages where entry.page.kind == .signIn {
            throw LibraryError.invalid("\(entry.name) is the Steam sign-in page, not a list: save the page while signed in")
        }
        let kinds = Set(pages.map { $0.page.kind }.filter { $0 != .unknownList })
        guard kinds.count <= 1 else {
            throw LibraryError.invalid("the files are pages of different lists (\(kinds.map(\.rawValue).sorted().joined(separator: ", "))); import one list at a time")
        }
        let kind = kinds.first ?? first.page.kind
        let numbered = pages.allSatisfy { $0.page.page != nil }
        let ordered = numbered ? pages.enumerated().sorted { ($0.element.page.page ?? 0, $0.offset) < ($1.element.page.page ?? 0, $1.offset) }.map(\.element) : pages
        var set = WantedPageSet(kind: kind, entries: [], declaredTotal: nil, collectionID: nil, collectionTitle: nil, missingPages: [], notes: [])
        var seen: Set<String> = []
        var seenPages: Set<Int> = []
        var perPage: Int?
        for entry in ordered {
            let page = entry.page
            if page.entries.isEmpty { set.notes.append("\(entry.name): no Workshop items found") }
            for note in page.notes { set.notes.append("\(entry.name): \(note)") }
            for item in page.entries where seen.insert(item.workshopID).inserted { set.entries.append(item) }
            if let total = page.declaredTotal { set.declaredTotal = max(set.declaredTotal ?? 0, total) }
            if let number = page.page {
                if !seenPages.insert(number).inserted { set.notes.append("\(entry.name): page \(number) was given more than once") }
            }
            if let size = page.perPage { perPage = max(perPage ?? 0, size) }
            if set.collectionID == nil { set.collectionID = page.collectionID }
            if set.collectionTitle == nil { set.collectionTitle = page.collectionTitle }
        }
        if kind != .collection, let total = set.declaredTotal, let perPage, perPage > 0, !seenPages.isEmpty {
            let expected = (total + perPage - 1) / perPage
            if expected >= 1, expected <= 100_000 {
                set.missingPages = (1...expected).filter { !seenPages.contains($0) }
            }
        }
        return set
    }
}
