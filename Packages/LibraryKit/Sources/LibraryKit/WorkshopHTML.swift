import Foundation

// The few things the catalogue needs from an HTML page, written for the two classic pages of the
// Workshop (the item page and an author's page). This is not an HTML parser: it finds an element
// by a piece of its start tag, takes what is inside it, and turns markup into plain text. A page
// that does not have the expected pieces is reported by the page parsers as `format-changed`.

enum WorkshopHTML {
    // MARK: Character references

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "copy": "\u{00A9}", "reg": "\u{00AE}", "trade": "\u{2122}", "hellip": "\u{2026}", "mdash": "\u{2014}", "ndash": "\u{2013}",
        "laquo": "\u{00AB}", "raquo": "\u{00BB}", "bull": "\u{2022}", "middot": "\u{00B7}", "lsquo": "\u{2018}", "rsquo": "\u{2019}",
        "ldquo": "\u{201C}", "rdquo": "\u{201D}", "deg": "\u{00B0}", "times": "\u{00D7}", "euro": "\u{20AC}",
    ]

    /// Replaces `&amp;`, `&#39;`, `&#x27;` and the like. A reference this code does not know stays
    /// as it is written.
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            guard scalar == "&" else {
                result.append(scalar)
                index += 1
                continue
            }
            // A reference is at most 12 characters long and ends with a semicolon.
            var end = index + 1
            while end < scalars.count, end - index <= 12, scalars[end] != ";", scalars[end] != "&", scalars[end] != " " { end += 1 }
            guard end < scalars.count, scalars[end] == ";", end > index + 1 else {
                result.append(scalar)
                index += 1
                continue
            }
            var name = String.UnicodeScalarView()
            name.append(contentsOf: scalars[(index + 1)..<end])
            let body = String(name)
            var replacement: String?
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                if let value = UInt32(body.dropFirst(2), radix: 16), let decoded = Unicode.Scalar(value), value != 0 { replacement = String(decoded) }
            } else if body.hasPrefix("#") {
                if let value = UInt32(body.dropFirst(1)), let decoded = Unicode.Scalar(value), value != 0 { replacement = String(decoded) }
            } else {
                replacement = namedEntities[body]
            }
            if let replacement {
                result.append(contentsOf: replacement.unicodeScalars)
                index = end + 1
            } else {
                result.append(scalar)
                index += 1
            }
        }
        return String(result)
    }

    // MARK: Elements

    /// A page as bytes. Everything is searched in UTF-8, so that a page of a megabyte costs what
    /// a scan of a megabyte costs; the markup itself is ASCII, the text between it is cut out as
    /// whole byte ranges and decoded afterwards.
    struct Page {
        /// A start tag is looked for within this many bytes around a marker: the tags the parsers
        /// read are a few hundred bytes long.
        static let maximumStartTagBytes = 64 * 1024

        /// How many bytes the search for start tags may still look at. One counter for the whole
        /// page: a page of markers that open no tag (`<` and then the marker again and again, no
        /// `>`) cost a scan back to the last `<` and forward to the end of the page for every
        /// marker, minutes for a few hundred KB. A real page uses a small part of this.
        final class Work {
            var left: Int
            init(_ left: Int) { self.left = left }
        }

        let bytes: [UInt8]
        private let work: Work

        init(_ text: String) {
            bytes = Array(text.utf8)
            work = Work(Page.workAllowance(bytes.count))
        }

        init(_ data: Data) {
            bytes = Array(data)
            work = Work(Page.workAllowance(bytes.count))
        }

        static func workAllowance(_ count: Int) -> Int { 4 * 1024 * 1024 + 4 * count }

        /// True when the search for start tags has used up its allowance: every later search
        /// finds nothing, and the page parsers report the page as not in the known form.
        var workIsUsedUp: Bool { work.left <= 0 }

        var count: Int { bytes.count }

        func text(_ range: Range<Int>) -> String {
            String(decoding: bytes[range], as: UTF8.self)
        }

        /// The first place of `needle` at or after `from` and wholly before `until`.
        func find(_ needle: String, from: Int = 0, until: Int? = nil) -> Int? {
            let pattern = Array(needle.utf8)
            let limit = min(until ?? bytes.count, bytes.count)
            guard let first = pattern.first, from >= 0, limit - from >= pattern.count else { return nil }
            var index = from
            let last = limit - pattern.count
            while index <= last {
                if bytes[index] == first {
                    var offset = 1
                    while offset < pattern.count, bytes[index + offset] == pattern[offset] { offset += 1 }
                    if offset == pattern.count { return index }
                }
                index += 1
            }
            return nil
        }

        func contains(_ needle: String) -> Bool { find(needle) != nil }

        private func findByte(_ byte: UInt8, from: Int, until: Int) -> Int? {
            var index = from
            while index < until {
                if bytes[index] == byte { return index }
                index += 1
            }
            return nil
        }

        private func findByteBackwards(_ byte: UInt8, before: Int, floor: Int = 0) -> Int? {
            var index = before - 1
            while index >= floor {
                if bytes[index] == byte { return index }
                index -= 1
            }
            return nil
        }

        /// The index of the `>` that ends the start tag beginning at `start`: the first one
        /// outside a quoted attribute value.
        private func endOfTag(from start: Int, limit: Int) -> Int? {
            var quote: UInt8 = 0
            var index = start
            while index < limit {
                let byte = bytes[index]
                if quote != 0 {
                    if byte == quote { quote = 0 }
                } else if byte == 0x22 || byte == 0x27 {
                    quote = byte
                } else if byte == 0x3E {
                    return index
                }
                index += 1
            }
            return nil
        }

        private static func isNameByte(_ byte: UInt8) -> Bool {
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
        }

        private static func lower(_ byte: UInt8) -> UInt8 {
            byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte
        }

        /// The lower-case name of the tag whose `<` is at `open`.
        private func tagName(at open: Int, limit: Int) -> [UInt8] {
            var name: [UInt8] = []
            var index = open + 1
            while index < limit, Page.isNameByte(bytes[index]) {
                name.append(Page.lower(bytes[index]))
                index += 1
            }
            return name
        }

        /// True when the bytes at `index` spell `name` (compared without case) and the byte after
        /// them ends a tag name.
        private func hasName(_ name: [UInt8], at index: Int, limit: Int) -> Bool {
            guard index + name.count < limit else { return false }
            for offset in 0..<name.count where Page.lower(bytes[index + offset]) != name[offset] { return false }
            let after = bytes[index + name.count]
            return after == 0x3E || after == 0x2F || after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D
        }

        struct Element {
            /// The whole start tag, from `<` to `>`.
            var startTag: Range<Int>
            /// What is between the start tag and its end tag.
            var inner: Range<Int>
            /// The index after the end tag.
            var end: Int
        }

        /// The start tag around a marker found at `found`: the nearest `<` before it, when that
        /// tag is still open at the marker.
        private func startTag(around found: Int, markerLength: Int, limit: Int) -> Range<Int>? {
            guard work.left > 0 else { return nil }
            // `found + 1`: a marker may itself start with the `<` of its tag ("<tr").
            let floor = max(0, found + 1 - Page.maximumStartTagBytes)
            guard let open = findByteBackwards(0x3C, before: found + 1, floor: floor) else {
                work.left -= found + 1 - floor
                return nil
            }
            let window = min(limit, open + Page.maximumStartTagBytes)
            guard let close = endOfTag(from: open, limit: window) else {
                work.left -= window - open
                return nil
            }
            work.left -= close - open + 1
            guard close >= found + markerLength else { return nil }
            return open..<(close + 1)
        }

        /// The first element, at or after `from`, whose start tag contains `marker` (for example
        /// `id="RequiredItems"`). Elements of the same name inside it are counted, so that the
        /// inner part ends at the element's own end tag. Nil when there is no such element or it
        /// never ends.
        func element(startTagContaining marker: String, from: Int = 0, until: Int? = nil) -> Element? {
            let limit = min(until ?? bytes.count, bytes.count)
            let markerLength = marker.utf8.count
            var search = from
            while work.left > 0, let found = find(marker, from: search, until: limit) {
                search = found + markerLength
                guard let tag = startTag(around: found, markerLength: markerLength, limit: limit) else { continue }
                let name = tagName(at: tag.lowerBound, limit: limit)
                guard !name.isEmpty else { continue }
                let innerStart = tag.upperBound
                if bytes[tag.upperBound - 2] == 0x2F { return Element(startTag: tag, inner: innerStart..<innerStart, end: innerStart) }
                var depth = 1
                var cursor = innerStart
                while let next = findByte(0x3C, from: cursor, until: limit) {
                    cursor = next + 1
                    guard cursor < limit else { break }
                    if bytes[cursor] == 0x2F {
                        if hasName(name, at: cursor + 1, limit: limit) {
                            depth -= 1
                            if depth == 0 {
                                let end = findByte(0x3E, from: cursor, until: limit).map { $0 + 1 } ?? limit
                                return Element(startTag: tag, inner: innerStart..<next, end: end)
                            }
                        }
                    } else if hasName(name, at: cursor, limit: limit) {
                        depth += 1
                    }
                }
                return nil
            }
            return nil
        }

        /// Every element whose start tag contains `marker`, in the order of the page; an element
        /// inside an earlier match is not returned again.
        func elements(startTagContaining marker: String, from: Int = 0, until: Int? = nil, limit: Int = 1000) -> [Element] {
            var result: [Element] = []
            var cursor = from
            let stop = min(until ?? bytes.count, bytes.count)
            while result.count < limit, cursor < stop, let element = element(startTagContaining: marker, from: cursor, until: stop) {
                result.append(element)
                cursor = max(element.end, cursor + 1)
            }
            return result
        }

        /// Every start tag, at or after `from`, that contains `marker` (for elements without an
        /// end tag, such as `img` and `meta`, and for reading one attribute).
        func startTags(containing marker: String, from: Int = 0, until: Int? = nil, limit: Int = 1000) -> [Range<Int>] {
            var result: [Range<Int>] = []
            let stop = min(until ?? bytes.count, bytes.count)
            let markerLength = marker.utf8.count
            var search = from
            while result.count < limit, work.left > 0, let found = find(marker, from: search, until: stop) {
                search = found + markerLength
                guard let tag = startTag(around: found, markerLength: markerLength, limit: stop) else { continue }
                result.append(tag)
                search = max(search, tag.upperBound)
            }
            return result
        }

        /// The value of an attribute of the start tag in `tag`.
        func attribute(_ name: String, of tag: Range<Int>) -> String? {
            WorkshopHTML.attribute(name, in: text(tag))
        }
    }

    /// The value of an attribute inside the text of one start tag.
    static func attribute(_ name: String, in tag: String) -> String? {
        for quote in ["\"", "'"] {
            var search = tag.startIndex..<tag.endIndex
            while let found = tag.range(of: name + "=" + quote, options: [.caseInsensitive], range: search) {
                // The name must start at a boundary ("data-appid" is not "appid").
                let boundary = found.lowerBound == tag.startIndex || tag[tag.index(before: found.lowerBound)].isWhitespace
                if boundary, let close = tag.range(of: quote, range: found.upperBound..<tag.endIndex) {
                    return decodeEntities(String(tag[found.upperBound..<close.lowerBound]))
                }
                search = found.upperBound..<tag.endIndex
            }
        }
        return nil
    }

    // MARK: Plain text

    private static let lineBreakTags: Set<String> = ["br", "hr"]
    private static let blockTags: Set<String> = ["p", "div", "li", "ul", "ol", "tr", "table", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre"]
    private static let droppedContent: Set<String> = ["script", "style", "iframe", "noscript"]

    /// The text of a piece of markup as a person reads it: tags removed, `<br>` and the ends of
    /// blocks as line breaks, a list item behind a bullet, character references decoded, runs of
    /// blank space folded, at most one empty line in a row.
    static func plainText<S: StringProtocol>(_ markup: S) -> String {
        var output = ""
        var index = markup.startIndex
        var pendingSpace = false

        func appendText(_ text: S.SubSequence) {
            for character in text {
                if character.isWhitespace && character != "\u{00A0}" {
                    pendingSpace = true
                } else {
                    if pendingSpace, !output.isEmpty, output.last != "\n" { output.append(" ") }
                    pendingSpace = false
                    output.append(character)
                }
            }
        }
        func lineBreak() {
            pendingSpace = false
            output.append("\n")
        }
        func blockBreak() {
            pendingSpace = false
            if !output.isEmpty, output.last != "\n" { output.append("\n") }
        }

        // The next `>` at or after a place is looked up once and kept while it is still ahead: a
        // run of `<` that open nothing would otherwise search the same stretch once each.
        var knownClose: S.Index?
        while index < markup.endIndex {
            guard let open = markup[index...].firstIndex(of: "<") else {
                appendText(markup[index...])
                break
            }
            appendText(markup[index..<open])
            if knownClose.map({ $0 < open }) ?? true { knownClose = markup[open...].firstIndex(of: ">") }
            guard let close = knownClose else {
                // A `<` that opens nothing is text.
                appendText(markup[open...])
                break
            }
            let tag = markup[markup.index(after: open)..<close]
            let isEnd = tag.hasPrefix("/")
            let name = String((isEnd ? tag.dropFirst() : tag[...]).prefix { $0.isLetter || $0.isNumber }).lowercased()
            index = markup.index(after: close)
            if name.isEmpty {
                // A comment or a declaration: skipped up to its `>`; a stray `<` with a space after it is text.
                if !tag.hasPrefix("!") && !tag.hasPrefix("?") && !isEnd {
                    appendText(markup[open...open])
                    index = markup.index(after: open)
                }
                continue
            }
            if droppedContent.contains(name), !isEnd {
                // Everything up to the matching end tag is not text.
                if let end = markup[index...].range(of: "</" + name, options: .caseInsensitive) {
                    index = markup[end.upperBound...].firstIndex(of: ">").map { markup.index(after: $0) } ?? markup.endIndex
                } else {
                    index = markup.endIndex
                }
                continue
            }
            if lineBreakTags.contains(name) {
                lineBreak()
            } else if blockTags.contains(name) {
                blockBreak()
                if name == "li", !isEnd { output.append("\u{2022} ") }
            }
        }

        let decoded = decodeEntities(output).replacingOccurrences(of: "\u{00A0}", with: " ")
        var lines: [String] = []
        var emptyRun = 0
        for line in decoded.split(separator: "\n", omittingEmptySubsequences: false) {
            // Blank space that came out of character references is folded like any other.
            let trimmed = line.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            if trimmed.isEmpty {
                emptyRun += 1
                if emptyRun <= 1, !lines.isEmpty { lines.append("") }
            } else {
                emptyRun = 0
                lines.append(trimmed)
            }
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    // MARK: Numbers and dates as the classic pages write them

    /// "48,210" or "1 234" as a number; nil when the text holds no digits or something else.
    static func count(_ text: String) -> Int64? {
        let digits = text.unicodeScalars.filter { $0 != "," && $0 != "." && $0 != " " && $0 != "\u{00A0}" }
        guard !digits.isEmpty, digits.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }), digits.count <= 18 else { return nil }
        return Int64(String(String.UnicodeScalarView(digits)))
    }

    /// The first run of digits (with thousands separators) in a text: "1,204 collections" gives 1204.
    static func leadingCount(_ text: String) -> Int64? {
        var run = ""
        for character in text.trimmingCharacters(in: .whitespacesAndNewlines) {
            if character.isASCII, character.isNumber || character == "," { run.append(character) } else { break }
        }
        return run.isEmpty ? nil : count(run)
    }

    /// "6.412 MB" as bytes. Steam counts in thousands here (a file of 6,412,300 bytes reads
    /// 6.412 MB), so the result is exact to the page's three decimals and no further.
    static func byteCount(_ text: String) -> Int64? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 2, let value = Double(parts[0].replacingOccurrences(of: ",", with: "")), value.isFinite, value >= 0 else { return nil }
        let factor: Double
        switch parts[1].uppercased() {
        case "B", "BYTES": factor = 1
        case "KB": factor = 1e3
        case "MB": factor = 1e6
        case "GB": factor = 1e9
        case "TB": factor = 1e12
        default: return nil
        }
        let bytes = (value * factor).rounded()
        guard bytes <= Double(WorkshopFileDetails.maximumPlausibleSize) else { return nil }
        return Int64(bytes)
    }

    private static let months = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]

    /// A date of the classic pages, "14 Jul, 2021 @ 9:26am" or, in the running year, "9 Nov @ 3:41pm",
    /// as seconds since 1970. A signed-out page writes Pacific time (checked against the API's
    /// `time_created` for a summer and a winter date on 2026-12-02); the result is exact to the minute.
    /// A date without a year is taken from the year of `now` in that zone, or the one before when
    /// that would lie in the future.
    static func pageDate(_ text: String, now: Date) -> Int64? {
        guard let zone = TimeZone(identifier: "America/Los_Angeles") else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let cleaned = text.replacingOccurrences(of: ",", with: " ").replacingOccurrences(of: "@", with: " ")
        let parts = cleaned.split(whereSeparator: { $0.isWhitespace }).map { String($0).lowercased() }
        guard parts.count == 3 || parts.count == 4 else { return nil }
        // Both orders are read: "14 Jul" and "Jul 14".
        var day: Int?
        var month: Int?
        for part in parts.prefix(2) {
            if let number = Int(part), (1...31).contains(number) { day = number } else if let known = months[String(part.prefix(3))] { month = known }
        }
        guard let day, let month else { return nil }
        var year: Int?
        if parts.count == 4 {
            guard let number = Int(parts[2]), (2000...2100).contains(number) else { return nil }
            year = number
        }
        let clock = parts[parts.count - 1]
        let isPM = clock.hasSuffix("pm")
        guard isPM || clock.hasSuffix("am") else { return nil }
        let numbers = clock.dropLast(2).split(separator: ":")
        guard numbers.count == 2, let hour12 = Int(numbers[0]), let minute = Int(numbers[1]), (1...12).contains(hour12), (0...59).contains(minute) else { return nil }
        let hour = (hour12 % 12) + (isPM ? 12 : 0)
        func date(year: Int) -> Date? {
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = day
            components.hour = hour
            components.minute = minute
            guard let date = calendar.date(from: components), calendar.component(.day, from: date) == day else { return nil }
            return date
        }
        if let year { return date(year: year).map { Int64($0.timeIntervalSince1970) } }
        let thisYear = calendar.component(.year, from: now)
        guard let candidate = date(year: thisYear) else { return date(year: thisYear - 1).map { Int64($0.timeIntervalSince1970) } }
        // A day of slack: the page may have been made a moment after `now` was read.
        if candidate.timeIntervalSince(now) > 86_400, let earlier = date(year: thisYear - 1) { return Int64(earlier.timeIntervalSince1970) }
        return Int64(candidate.timeIntervalSince1970)
    }
}
