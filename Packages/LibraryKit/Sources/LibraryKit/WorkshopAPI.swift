import Foundation

/// The two keyless methods of the Steam Web API that the library uses, and the preview images.
///
/// What leaves this Mac: Workshop file ids in the body of a POST request, and a GET request for a
/// preview image address that the API returned. No key, no cookie, no account id; the client
/// name is the generic `userAgent` below. Request and reply shapes were checked against the live
/// API on 2026-11-18 (see the README).
public final class WorkshopClient: Sendable {
    public struct Configuration: Sendable {
        public var apiBase = "https://api.steampowered.com"
        public var userAgent = "driftglass-library/0.1"
        /// Seconds for one request.
        public var requestTimeout: Double = 20
        /// Ids per `GetPublishedFileDetails` request; the API was measured with 100.
        public var batchSize = 100
        /// The shortest time between the starts of two requests.
        public var pacingSeconds: Double = 1.0
        /// Attempts per request, the first one included.
        public var maximumAttempts = 4
        /// The wait before the second attempt; it doubles for every further one.
        public var backoffSeconds: Double = 2.0
        public var maximumBackoffSeconds: Double = 60
        public var maximumReplyBytes = 16 * 1024 * 1024
        /// How deep collections inside collections are followed.
        public var maximumCollectionDepth = 3
        public var maximumPreviewBytes = 8 * 1024 * 1024
        /// A preview is fetched only over https from a host that ends in one of these.
        public var previewHostSuffixes = ["steamusercontent.com", "steamstatic.com", "akamaihd.net"]
        /// Makes the configuration of the session. Replaceable for tests (a configuration with a
        /// `URLProtocol` stub). The client makes the session itself, with its own delegate, so
        /// that a reply is counted while it arrives.
        public var makeSessionConfiguration: @Sendable (Configuration) -> URLSessionConfiguration = { configuration in
            let session = URLSessionConfiguration.ephemeral
            session.httpCookieStorage = nil
            session.httpShouldSetCookies = false
            session.urlCredentialStorage = nil
            session.urlCache = nil
            session.timeoutIntervalForRequest = configuration.requestTimeout
            session.timeoutIntervalForResource = configuration.requestTimeout * 3
            session.httpAdditionalHeaders = ["User-Agent": configuration.userAgent]
            return session
        }
        /// Waits. Replaceable for tests.
        public var sleep: @Sendable (Double) async -> Void = { seconds in
            guard seconds > 0 else { return }
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
        }

        public init() {}
    }

    /// The items of a collection in its own order, with collections inside it unfolded in place.
    public struct CollectionContents: Sendable, Equatable {
        public var collectionID: String
        public var itemIDs: [String]
        public var nestedCollections: [String]
        public var notes: [String]
    }

    private actor Pacer {
        private var next = Date.distantPast

        /// Reserves the next free start time and returns how long to wait for it.
        func reserve(interval: Double) -> Double {
            let now = Date()
            let start = max(now, next)
            next = start.addingTimeInterval(interval)
            return start.timeIntervalSince(now)
        }
    }

    public let configuration: Configuration
    private let session: URLSession
    private let receiver = BoundedReceiver()
    private let pacer = Pacer()

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        session = URLSession(configuration: configuration.makeSessionConfiguration(configuration), delegate: receiver, delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    // MARK: Transport

    static func formBody(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let pairs = fields.map { name, value in
            (name.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }
        return Data(pairs.joined(separator: "&").utf8)
    }

    private enum Attempt {
        case success(Data)
        case retry(after: Double?, reason: String)
        case failure(String)
    }

    /// A redirect is followed only to an https address of the kind of host the request went to,
    /// and never to a sign-in address (rule 6 of the increment 11 contract).
    private func mayFollow(_ target: URL, from origin: URL?, preview: Bool) -> Bool {
        guard !WorkshopRequestRules.isSignIn(target), target.scheme?.lowercased() == "https", let host = target.host?.lowercased() else { return false }
        if preview { return configuration.previewHostSuffixes.contains { host == $0 || host.hasSuffix("." + $0) } }
        return host == origin?.host?.lowercased()
    }

    private func attempt(_ request: URLRequest, what: String, limit: Int, preview: Bool) async -> Attempt {
        do {
            let origin = request.url
            let (data, response) = try await receiver.fetch(request, limit: limit, allowRedirect: { [self] target in mayFollow(target, from: origin, preview: preview) }, in: session)
            guard let http = response as? HTTPURLResponse else { return .failure("\(what): no HTTP reply") }
            switch http.statusCode {
            case 200:
                return .success(data)
            case 429, 500...599:
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap { Double($0) }
                return .retry(after: retryAfter, reason: "\(what): HTTP \(http.statusCode)")
            default:
                return .failure("\(what): HTTP \(http.statusCode)")
            }
        } catch let error as BoundedReceiver.TooLarge {
            // Not tried again: the same server would send the same reply.
            return .failure("\(what): the reply is larger than \(error.limit) bytes")
        } catch let refused as BoundedReceiver.RedirectRefused {
            return .failure("\(what): a redirect to \(refused.target.host ?? "another address") is not followed")
        } catch {
            return .retry(after: nil, reason: "\(what): \(error.localizedDescription)")
        }
    }

    /// Sends a request with pacing, a time limit and retries with back-off. A reply larger than
    /// `limit` bytes is refused as soon as its announced length or the bytes received so far
    /// pass the limit; it is never held in memory as a whole.
    private func send(_ request: URLRequest, what: String, limit: Int, preview: Bool = false) async throws -> Data {
        var attemptNumber = 0
        while true {
            attemptNumber += 1
            await configuration.sleep(await pacer.reserve(interval: configuration.pacingSeconds))
            switch await attempt(request, what: what, limit: limit, preview: preview) {
            case .success(let data):
                return data
            case .failure(let reason):
                throw LibraryError.network(reason)
            case .retry(let after, let reason):
                guard attemptNumber < configuration.maximumAttempts else {
                    throw LibraryError.network("\(reason) (after \(attemptNumber) attempts)")
                }
                let backoff = configuration.backoffSeconds * pow(2, Double(attemptNumber - 1))
                await configuration.sleep(min(configuration.maximumBackoffSeconds, max(backoff, after ?? 0)))
            }
        }
    }

    private func post(method: String, fields: [(String, String)]) async throws -> [String: Any] {
        guard let url = URL(string: configuration.apiBase + "/ISteamRemoteStorage/\(method)/v1/") else {
            throw LibraryError.invalid("the API address \(configuration.apiBase) is not a URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.requestTimeout
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(configuration.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpShouldHandleCookies = false
        request.httpBody = WorkshopClient.formBody(fields)
        let data = try await send(request, what: method, limit: configuration.maximumReplyBytes)
        guard let object = BoundedJSON.object(data),
              let response = object["response"] as? [String: Any] else {
            throw LibraryError.network("\(method): the reply is not the expected JSON")
        }
        return response
    }

    // MARK: Lenient field access

    static func int64(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber {
            // A JSON number with a fraction or an exponent (1e30) is a double; it counts only
            // when it is a whole number that fits.
            if CFNumberIsFloatType(number) { return Int64(exactly: number.doubleValue) }
            return number.int64Value
        }
        if let text = value as? String { return Int64(text) }
        return nil
    }

    static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    static func checkedIDs(_ ids: [String]) throws -> [String] {
        try ids.map { id in
            guard let normal = WorkshopID.normalize(id) else { throw LibraryError.invalid("\(id) is not a Workshop id") }
            return normal
        }
    }

    // MARK: GetPublishedFileDetails

    /// Reads one reply of `GetPublishedFileDetails`. An entry with a result other than 1 (9 for a
    /// removed, hidden or unknown file) carries nothing but the id and the result.
    static func parseFileDetails(_ response: [String: Any], fetchedAt: Int64) -> [WorkshopFileDetails] {
        var records: [WorkshopFileDetails] = []
        for case let entry as [String: Any] in (response["publishedfiledetails"] as? [Any]) ?? [] {
            guard let id = string(entry["publishedfileid"]).flatMap({ WorkshopID.normalize($0) }) else { continue }
            var record = WorkshopFileDetails(workshopID: id, result: Int(int64(entry["result"]) ?? 0), fetchedAt: fetchedAt)
            if record.result == 1 {
                record.title = string(entry["title"])
                record.description = string(entry["description"])
                record.fileSize = int64(entry["file_size"]).flatMap { WorkshopFileDetails.plausibleSize($0) }
                record.previewURL = string(entry["preview_url"]).flatMap { $0.isEmpty ? nil : $0 }
                record.timeCreated = int64(entry["time_created"])
                record.timeUpdated = int64(entry["time_updated"])
                record.visibility = int64(entry["visibility"]).map { Int($0) }
                record.banned = (int64(entry["banned"]) ?? 0) != 0
                var tags: [String] = []
                for case let tag as [String: Any] in (entry["tags"] as? [Any]) ?? [] {
                    if let name = string(tag["tag"]), !name.isEmpty { tags.append(name) }
                }
                record.tags = tags
                record.kind = WorkshopFileDetails.kind(fromTags: tags)
                record.contentRating = WorkshopFileDetails.contentRating(fromTags: tags)
                record.creatorAppID = int64(entry["creator_app_id"]).map { Int($0) }
                record.consumerAppID = int64(entry["consumer_app_id"]).map { Int($0) }
                record.subscriptions = int64(entry["subscriptions"])
                record.favorited = int64(entry["favorited"])
                record.views = int64(entry["views"])
                // The author's public id; the API writes it as a string of 17 digits.
                record.creator = WorkshopFileDetails.steamID(string(entry["creator"]) ?? int64(entry["creator"]).map { String($0) })
                // The manifest of the file's content now; the Steam client names the same number
                // for a copy it holds (schema 7).
                record.hcontentFile = string(entry["hcontent_file"]).flatMap { WorkshopID.normalize($0) }
            }
            records.append(record)
        }
        return records
    }

    /// The details of at most `batchSize` files, in one request.
    ///
    /// Only clear answers are returned: result 1 (available) and result 9 (removed, hidden or
    /// friends-only). An id that the reply leaves out, or answers with another result (a passing
    /// failure on Steam's side), gets no record, so that a bad reply never overwrites what is
    /// known; `refreshMetadata` counts such ids as unanswered and asks again next time. A reply
    /// without the `publishedfiledetails` list, or with none of the ids, is a failed request.
    public func fileDetails(batch ids: [String]) async throws -> [WorkshopFileDetails] {
        let ids = try WorkshopClient.checkedIDs(ids)
        guard !ids.isEmpty else { return [] }
        guard ids.count <= configuration.batchSize else {
            throw LibraryError.invalid("at most \(configuration.batchSize) ids per request")
        }
        var fields = [("itemcount", String(ids.count))]
        for (index, id) in ids.enumerated() { fields.append(("publishedfileids[\(index)]", id)) }
        let response = try await post(method: "GetPublishedFileDetails", fields: fields)
        guard response["publishedfiledetails"] is [Any] else {
            throw LibraryError.network("GetPublishedFileDetails: the reply holds no publishedfiledetails list")
        }
        let fetchedAt = Int64(Date().timeIntervalSince1970)
        let parsed = WorkshopClient.parseFileDetails(response, fetchedAt: fetchedAt)
        var byID: [String: WorkshopFileDetails] = [:]
        for record in parsed where record.result == 1 || record.result == 9 { byID[record.workshopID] = record }
        let answered = ids.compactMap { byID[$0] }
        guard !answered.isEmpty else {
            throw LibraryError.network("GetPublishedFileDetails: the reply answers none of the \(ids.count) ids asked for")
        }
        return answered
    }

    /// The details of any number of files, asked for in batches. Ids without a clear answer are
    /// left out (see `fileDetails(batch:)`).
    public func fileDetails(ids: [String]) async throws -> [WorkshopFileDetails] {
        var all: [WorkshopFileDetails] = []
        var start = 0
        while start < ids.count {
            let end = min(ids.count, start + configuration.batchSize)
            all += try await fileDetails(batch: Array(ids[start..<end]))
            start = end
        }
        return all
    }

    // MARK: GetCollectionDetails

    struct CollectionChild: Equatable {
        var id: String
        var sortOrder: Int64
        var isCollection: Bool
    }

    /// Reads one reply of `GetCollectionDetails`: collection id to its result and children.
    static func parseCollectionDetails(_ response: [String: Any]) -> [String: (result: Int, children: [CollectionChild])] {
        var collections: [String: (result: Int, children: [CollectionChild])] = [:]
        for case let entry as [String: Any] in (response["collectiondetails"] as? [Any]) ?? [] {
            guard let id = string(entry["publishedfileid"]).flatMap({ WorkshopID.normalize($0) }) else { continue }
            var children: [CollectionChild] = []
            for case let child as [String: Any] in (entry["children"] as? [Any]) ?? [] {
                guard let childID = string(child["publishedfileid"]).flatMap({ WorkshopID.normalize($0) }) else { continue }
                children.append(CollectionChild(id: childID, sortOrder: int64(child["sortorder"]) ?? Int64(children.count),
                                                isCollection: (int64(child["filetype"]) ?? 0) == 2))
            }
            // The order of the collection is `sortorder`; equal values keep the order of the reply.
            let ordered = children.enumerated().sorted { ($0.element.sortOrder, $0.offset) < ($1.element.sortOrder, $1.offset) }.map(\.element)
            collections[id] = (Int(int64(entry["result"]) ?? 0), ordered)
        }
        return collections
    }

    /// The items of a Workshop collection in its order. The collection has to be public or
    /// unlisted; for a hidden or friends-only one the API answers with result 9.
    public func collectionItems(id: String) async throws -> CollectionContents {
        guard let root = WorkshopID.normalize(id) else { throw LibraryError.invalid("\(id) is not a Workshop id") }
        var contents = CollectionContents(collectionID: root, itemIDs: [], nestedCollections: [], notes: [])
        var visited: Set<String> = [root]
        var seenItems: Set<String> = []

        func unfold(_ collectionID: String, depth: Int) async throws {
            let response = try await post(method: "GetCollectionDetails", fields: [("collectioncount", "1"), ("publishedfileids[0]", collectionID)])
            guard let entry = WorkshopClient.parseCollectionDetails(response)[collectionID], entry.result == 1 else {
                if depth == 0 {
                    throw LibraryError.notFound("the Web API does not return collection \(collectionID): it is not a collection, or it is hidden, friends-only or removed")
                }
                contents.notes.append("collection \(collectionID) inside the collection could not be read; skipped")
                return
            }
            for child in entry.children {
                if child.isCollection {
                    guard visited.insert(child.id).inserted else { continue }
                    contents.nestedCollections.append(child.id)
                    if depth + 1 > configuration.maximumCollectionDepth {
                        contents.notes.append("collection \(child.id) is nested deeper than \(configuration.maximumCollectionDepth) levels; not followed")
                        continue
                    }
                    try await unfold(child.id, depth: depth + 1)
                } else if seenItems.insert(child.id).inserted {
                    contents.itemIDs.append(child.id)
                }
            }
        }
        try await unfold(root, depth: 0)
        return contents
    }

    // MARK: Preview images

    /// The file extension for image bytes, by their first bytes; nil when they are not an image
    /// this package stores.
    static func imageExtension(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if bytes.count >= 12, bytes.starts(with: [0x52, 0x49, 0x46, 0x46]), Array(bytes[8..<12]) == [0x57, 0x45, 0x42, 0x50] { return "webp" }
        return nil
    }

    func checkedPreviewURL(_ text: String) throws -> URL {
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              configuration.previewHostSuffixes.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else {
            throw LibraryError.invalid("the preview address is not an https address of a Steam image host")
        }
        return url
    }

    /// Fetches a preview image. The address must be https on one of the Steam image hosts, and
    /// the reply must be an image of at most `maximumPreviewBytes`.
    public func fetchPreview(address: String) async throws -> (data: Data, fileExtension: String) {
        let url = try checkedPreviewURL(address)
        var request = URLRequest(url: url)
        request.timeoutInterval = configuration.requestTimeout
        request.setValue(configuration.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpShouldHandleCookies = false
        let data = try await send(request, what: "preview", limit: configuration.maximumPreviewBytes, preview: true)
        guard let fileExtension = WorkshopClient.imageExtension(data) else {
            throw LibraryError.network("the preview is not a PNG, JPEG, GIF or WebP image")
        }
        return (data, fileExtension)
    }
}

/// A folder of preview images with a size limit. The oldest files go first.
public struct PreviewCache: Sendable {
    public let directory: URL
    public var maximumBytes: Int64

    public static let defaultMaximumBytes: Int64 = 256 * 1024 * 1024

    public init(directory: URL, maximumBytes: Int64 = PreviewCache.defaultMaximumBytes) {
        self.directory = directory
        self.maximumBytes = maximumBytes
    }

    /// Writes the image of one Workshop file and returns the file name. An older image of the
    /// same file is replaced.
    public func store(workshopID: String, data: Data, fileExtension: String) throws -> String {
        guard let id = WorkshopID.normalize(workshopID) else { throw LibraryError.invalid("\(workshopID) is not a Workshop id") }
        guard ["png", "jpg", "gif", "webp"].contains(fileExtension) else { throw LibraryError.invalid("\(fileExtension) is not an image type of the cache") }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let name = "\(id).\(fileExtension)"
            let temporary = directory.appendingPathComponent(".tmp-\(UUID().uuidString)")
            try data.write(to: temporary)
            for other in ["png", "jpg", "gif", "webp"] where other != fileExtension {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).\(other)"))
            }
            let final = directory.appendingPathComponent(name)
            guard rename(temporary.path, final.path) == 0 else {
                try? FileManager.default.removeItem(at: temporary)
                throw PathTools.posixError("cannot write", final.path)
            }
            return name
        } catch let error as LibraryError {
            throw error
        } catch {
            throw LibraryError.io("cannot write the preview of \(id): \(error.localizedDescription)")
        }
    }

    private func entries() -> [(name: String, size: Int64, modified: Double)] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        var result: [(name: String, size: Int64, modified: Double)] = []
        for name in names {
            var info = stat()
            guard lstat(directory.appendingPathComponent(name).path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { continue }
            result.append((name, Int64(info.st_size), Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9))
        }
        return result
    }

    public func totalBytes() -> Int64 { entries().reduce(0) { $0 + $1.size } }

    /// Removes the oldest files until the cache is within its limit. Returns the removed names.
    @discardableResult
    public func evict() -> [String] {
        var all = entries().sorted { ($0.modified, $0.name) < ($1.modified, $1.name) }
        var total = all.reduce(0) { $0 + $1.size }
        var removed: [String] = []
        while total > maximumBytes, !all.isEmpty {
            let oldest = all.removeFirst()
            if (try? FileManager.default.removeItem(at: directory.appendingPathComponent(oldest.name))) != nil {
                removed.append(oldest.name)
            }
            total -= oldest.size
        }
        return removed
    }
}

public struct MetadataRefreshSummary: Codable, Sendable, Equatable {
    public var requested = 0
    public var fetched = 0
    public var available = 0
    /// Removed from the Workshop, hidden, or never existed (result 9 and the like).
    public var unavailable = 0
    public var collections = 0
    public var otherApp = 0
    /// Ids the replies left out or did not answer clearly; nothing was stored for them.
    public var unanswered = 0
    public var previewsFetched = 0
    public var previewsFailed = 0
    public var previewsEvicted = 0
    public var problems: [String] = []

    public init() {}
}

extension LibraryStore {
    /// Asks the Web API about `ids` in batches and stores the answers batch by batch, so that
    /// what was fetched before a network failure is kept. With `fetchPreviews`, the preview images
    /// of available files that have none in the cache are fetched afterwards.
    ///
    /// `progress` is called after every batch with the number of ids asked so far and the total.
    public func refreshMetadata(ids: [String], client: WorkshopClient, fetchPreviews: Bool = false,
                                previewLimitBytes: Int64 = PreviewCache.defaultMaximumBytes,
                                progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil) async throws -> MetadataRefreshSummary {
        var summary = MetadataRefreshSummary()
        var unique: [String] = []
        var seen: Set<String> = []
        for id in try WorkshopClient.checkedIDs(ids) where seen.insert(id).inserted { unique.append(id) }
        summary.requested = unique.count
        var fetched: [WorkshopFileDetails] = []
        var start = 0
        while start < unique.count {
            let end = min(unique.count, start + client.configuration.batchSize)
            let batch = Array(unique[start..<end])
            let records = try await client.fileDetails(batch: batch)
            try saveMetadata(records)
            fetched += records
            let answered = Set(records.map(\.workshopID))
            let missing = batch.filter { !answered.contains($0) }
            summary.unanswered += missing.count
            if !missing.isEmpty, summary.problems.count < 20 {
                summary.problems.append("no clear answer for \(missing.count) id\(missing.count == 1 ? "" : "s") (\(missing.prefix(5).joined(separator: ", "))\(missing.count > 5 ? ", …" : "")); nothing stored, asked again next time")
            }
            start = end
            progress?(end, unique.count)
        }
        summary.fetched = fetched.count
        for record in fetched {
            switch record.status {
            case .available: summary.available += 1
            case .unavailable: summary.unavailable += 1
            case .collection: summary.collections += 1
            case .otherApp: summary.otherApp += 1
            }
        }
        guard fetchPreviews else { return summary }
        let cache = PreviewCache(directory: paths.previewCache, maximumBytes: previewLimitBytes)
        for record in fetched where record.status == .available {
            guard let address = record.previewURL else { continue }
            if let existing = try metadata(workshopID: record.workshopID)?.previewFile,
               FileManager.default.fileExists(atPath: paths.previewCache.appendingPathComponent(existing).path) {
                continue
            }
            do {
                let preview = try await client.fetchPreview(address: address)
                let name = try cache.store(workshopID: record.workshopID, data: preview.data, fileExtension: preview.fileExtension)
                try setPreviewFile(workshopID: record.workshopID, file: name)
                summary.previewsFetched += 1
            } catch {
                summary.previewsFailed += 1
                if summary.problems.count < 20 { summary.problems.append("preview of \(record.workshopID): \(error)") }
            }
        }
        summary.previewsEvicted = cache.evict().count
        return summary
    }

    /// Fetches the preview images that the stored metadata names and the cache does not hold:
    /// for `ids`, or for every available Workshop file the library knows when `ids` is nil.
    /// Nothing is asked of the Web API; only the image addresses it returned earlier are fetched.
    ///
    /// A preview that fails is counted and the next one is tried. After `stopAfterFailures`
    /// failures in a row the rest is left for the next call (without a network every one of them
    /// would wait through its retries), and a problem line says so. `progress` is called after
    /// every image with the number done so far and the total.
    public func fetchMissingPreviews(ids: [String]? = nil, client: WorkshopClient,
                                     previewLimitBytes: Int64 = PreviewCache.defaultMaximumBytes,
                                     stopAfterFailures: Int = 3,
                                     progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil) async throws -> MetadataRefreshSummary {
        var summary = MetadataRefreshSummary()
        var wanted = try idsWithoutPreview()
        if let ids {
            let chosen = Set(try WorkshopClient.checkedIDs(ids))
            wanted = wanted.filter { chosen.contains($0) }
        }
        summary.requested = wanted.count
        guard !wanted.isEmpty else { return summary }
        let cache = PreviewCache(directory: paths.previewCache, maximumBytes: previewLimitBytes)
        var failuresInARow = 0
        for (index, id) in wanted.enumerated() {
            if Task.isCancelled { break }
            guard let address = try metadata(workshopID: id)?.previewURL else {
                progress?(index + 1, wanted.count)
                continue
            }
            do {
                let preview = try await client.fetchPreview(address: address)
                let name = try cache.store(workshopID: id, data: preview.data, fileExtension: preview.fileExtension)
                try setPreviewFile(workshopID: id, file: name)
                summary.previewsFetched += 1
                failuresInARow = 0
            } catch {
                summary.previewsFailed += 1
                failuresInARow += 1
                if summary.problems.count < 20 { summary.problems.append("preview of \(id): \(error)") }
                if failuresInARow >= max(1, stopAfterFailures) {
                    summary.problems.append("stopped after \(failuresInARow) failures in a row; \(wanted.count - index - 1) previews are left for the next time")
                    progress?(index + 1, wanted.count)
                    break
                }
            }
            progress?(index + 1, wanted.count)
        }
        summary.previewsEvicted = cache.evict().count
        return summary
    }
}

/// Collects the bodies of the client's requests and stops a reply as soon as it is larger than its
/// limit, by its announced length or by what has arrived. One per client session.
final class BoundedReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct TooLarge: Error {
        let limit: Int
    }

    /// A redirect the caller's rule did not allow; it was not followed.
    struct RedirectRefused: Error {
        let target: URL
    }

    private struct Pending {
        var limit: Int
        var data = Data()
        var response: URLResponse?
        var tooLarge = false
        /// Says whether a redirect to this address may be followed; nil follows every redirect.
        var allowRedirect: (@Sendable (URL) -> Bool)?
        var refusedRedirect: URL?
        /// Says, as the body arrives, that what has come is all the caller needs: the transfer is
        /// then stopped and what came is the answer (a GIF's first frame from a host that ignores
        /// `Range`).
        var enough: (@Sendable (Data) -> Bool)?
        var complete = false
        let continuation: CheckedContinuation<(Data, URLResponse), Error>
    }

    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]

    /// `allowRedirect` is asked for every redirect of this request. When it says no, the redirect
    /// is not followed, the transfer is stopped and `RedirectRefused` is thrown.
    func fetch(_ request: URLRequest, limit: Int, allowRedirect: (@Sendable (URL) -> Bool)? = nil, enough: (@Sendable (Data) -> Bool)? = nil,
               in session: URLSession) async throws -> (Data, URLResponse) {
        let task = session.dataTask(with: request)
        let identifier = task.taskIdentifier
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, URLResponse), Error>) in
                lock.withLock { pending[identifier] = Pending(limit: limit, allowRedirect: allowRedirect, enough: enough, continuation: continuation) }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let follow: Bool = lock.withLock {
            guard var entry = pending[task.taskIdentifier], let allow = entry.allowRedirect else { return true }
            guard let target = request.url, allow(target) else {
                entry.refusedRedirect = request.url ?? response.url
                pending[task.taskIdentifier] = entry
                return false
            }
            return true
        }
        if follow {
            completionHandler(request)
        } else {
            completionHandler(nil)
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let allow: Bool = lock.withLock {
            guard var entry = pending[dataTask.taskIdentifier] else { return false }
            entry.response = response
            if response.expectedContentLength > Int64(entry.limit) { entry.tooLarge = true }
            pending[dataTask.taskIdentifier] = entry
            return !entry.tooLarge
        }
        completionHandler(allow ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let stop: Bool = lock.withLock {
            guard var entry = pending[dataTask.taskIdentifier], !entry.tooLarge, !entry.complete else { return false }
            if entry.data.count + data.count > entry.limit {
                entry.tooLarge = true
                entry.data = Data()
            } else {
                entry.data.append(data)
                if let enough = entry.enough, (entry.response as? HTTPURLResponse)?.statusCode == 200, enough(entry.data) { entry.complete = true }
            }
            pending[dataTask.taskIdentifier] = entry
            return entry.tooLarge || entry.complete
        }
        if stop { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let entry = lock.withLock({ pending.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let target = entry.refusedRedirect {
            entry.continuation.resume(throwing: RedirectRefused(target: target))
        } else if entry.tooLarge {
            entry.continuation.resume(throwing: TooLarge(limit: entry.limit))
        } else if entry.complete, let response = entry.response {
            entry.continuation.resume(returning: (entry.data, response))
        } else if let error {
            entry.continuation.resume(throwing: error)
        } else if let response = entry.response {
            entry.continuation.resume(returning: (entry.data, response))
        } else {
            entry.continuation.resume(throwing: URLError(.badServerResponse))
        }
    }
}
