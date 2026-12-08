import Foundation
import Testing
@testable import LibraryKit

// Everything in these tests is synthetic: item folders, a fake Steam tree, saved pages and API
// replies are written into temporary folders by the helpers below. No real Wallpaper Engine
// content, no real Steam folder and no network are used.

/// A temporary folder that a test removes when it ends.
struct Scratch {
    let url: URL

    init(_ label: String = "lk") {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileTree.removeTree(url.path)
    }

    func sub(_ name: String) -> URL { url.appendingPathComponent(name, isDirectory: true) }
}

func write(_ text: String, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(text.utf8).write(to: url)
}

func write(_ data: Data, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url)
}

func readText(_ url: URL) -> String? {
    (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
}

func exists(_ url: URL) -> Bool { FileTree.entryKind(atPath: url.path) != nil }

/// The error a body throws, when it is one of ours.
func libraryError(_ body: () throws -> Void) -> LibraryError? {
    do {
        try body()
        return nil
    } catch let error as LibraryError {
        return error
    } catch {
        return nil
    }
}

func libraryErrorAsync(_ body: () async throws -> Void) async -> LibraryError? {
    do {
        try await body()
        return nil
    } catch let error as LibraryError {
        return error
    } catch {
        return nil
    }
}

extension LibraryError {
    /// The case name, so that tests can say which kind of error they expect.
    var kind: String {
        switch self {
        case .database: return "database"
        case .io: return "io"
        case .notFound: return "notFound"
        case .invalid: return "invalid"
        case .insufficientSpace: return "insufficientSpace"
        case .sourceChanged: return "sourceChanged"
        case .verificationFailed: return "verificationFailed"
        case .steamAccessDenied: return "steamAccessDenied"
        case .network: return "network"
        case .schemaTooNew: return "schemaTooNew"
        case .busy: return "busy"
        }
    }
}

// MARK: Items

func int32(_ value: Int) -> Data {
    var little = Int32(value).littleEndian
    return withUnsafeBytes(of: &little) { Data($0) }
}

/// A PKG container as WEKit reads it: version string, entry table, payload.
func makePackage(_ entries: [(name: String, data: Data)]) -> Data {
    var data = Data()
    data.append(int32(8))
    data.append(Data("PKGV0001".utf8))
    data.append(int32(entries.count))
    var offset = 0
    for entry in entries {
        let name = Data(entry.name.utf8)
        data.append(int32(name.count))
        data.append(name)
        data.append(int32(offset))
        data.append(int32(entry.data.count))
        offset += entry.data.count
    }
    for entry in entries { data.append(entry.data) }
    return data
}

func jsonString(_ text: String) -> String {
    let data = (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8)
    return String(decoding: data, as: UTF8.self)
}

/// Writes a video wallpaper: project.json, a payload of `payloadBytes` bytes and a preview.
@discardableResult
func makeVideoItem(at folder: URL, title: String = "Clip", tags: [String] = ["Video"], rating: String? = "Everyone",
                   workshopID: String? = nil, payloadBytes: Int = 4096, description: String = "") -> URL {
    var fields = [
        "\"type\": \"video\"", "\"file\": \"clip.mp4\"", "\"title\": \(jsonString(title))", "\"preview\": \"preview.jpg\"",
        "\"description\": \(jsonString(description))",
        "\"tags\": [\(tags.map { jsonString($0) }.joined(separator: ", "))]",
    ]
    if let rating { fields.append("\"contentrating\": \(jsonString(rating))") }
    if let workshopID { fields.append("\"workshopid\": \"\(workshopID)\"") }
    write("{\n  " + fields.joined(separator: ",\n  ") + "\n}\n", to: folder.appendingPathComponent("project.json"))
    write(Data(repeating: 0x5A, count: payloadBytes), to: folder.appendingPathComponent("clip.mp4"))
    write(Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]), to: folder.appendingPathComponent("preview.jpg"))
    return folder
}

/// Writes a scene wallpaper whose scene.pkg holds a scene.json with two objects.
@discardableResult
func makeSceneItem(at folder: URL, title: String = "Scene", tags: [String] = ["Scene"]) -> URL {
    write("""
        {"type": "scene", "file": "scene.json", "title": \(jsonString(title)), "tags": [\(tags.map { jsonString($0) }.joined(separator: ", "))],
         "general": {"properties": {"schemecolor": {"type": "color", "value": "0 0 0", "text": "ui_browse_properties_scheme_color", "order": 0}}}}
        """, to: folder.appendingPathComponent("project.json"))
    let scene = """
        {"version": 1, "objects": [{"name": "text layer", "text": {"value": "hello"}}, {"name": "empty group"}]}
        """
    write(makePackage([("scene.json", Data(scene.utf8))]), to: folder.appendingPathComponent("scene.pkg"))
    return folder
}

@discardableResult
func makeWebItem(at folder: URL, title: String = "Page") -> URL {
    write("{\"type\": \"web\", \"file\": \"index.html\", \"title\": \(jsonString(title)), \"tags\": [\"Web\"]}", to: folder.appendingPathComponent("project.json"))
    write("<!doctype html><title>x</title>", to: folder.appendingPathComponent("index.html"))
    return folder
}

/// Sets the modification time of everything in a tree, so that it looks untouched for a while.
func age(_ folder: URL, seconds: Double) {
    let date = Date().addingTimeInterval(-seconds)
    if let snapshot = try? FileTree.snapshot(root: folder.path) {
        for entry in snapshot.entries where entry.kind != .symlink {
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.path + "/" + entry.path)
        }
    }
    try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.path)
}

// MARK: A fake Steam tree

struct FakeSteam {
    let root: URL
    static let bundle = "Steam.AppBundle/Steam/Contents/MacOS"

    init(in scratch: Scratch, name: String = "Steam") {
        root = scratch.sub(name)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
        // Files the library must never open.
        write("\"InstallConfigStore\" { \"secret\" \"TOKEN-MUST-NOT-BE-READ\" }", to: root.appendingPathComponent("config/config.vdf"))
        write("\"users\" { \"76561190000000000\" { \"AccountName\" \"someone\" } }", to: root.appendingPathComponent("config/loginusers.vdf"))
        write("TOKEN-MUST-NOT-BE-READ", to: root.appendingPathComponent("local.vdf"))
    }

    func workshopFolder(_ id: String, bundleInternal: Bool = false, base: URL? = nil) -> URL {
        let start = base ?? (bundleInternal ? root.appendingPathComponent(FakeSteam.bundle) : root)
        return start.appendingPathComponent("steamapps/workshop/content/431960/\(id)", isDirectory: true)
    }

    func depotItemFolder(_ id: String, bundleInternal: Bool = false) -> URL {
        let start = bundleInternal ? root.appendingPathComponent(FakeSteam.bundle) : root
        return start.appendingPathComponent("steamapps/content/app_431960/item_\(id)", isDirectory: true)
    }

    func baseDepotFolder(bundleInternal: Bool = false) -> URL {
        let start = bundleInternal ? root.appendingPathComponent(FakeSteam.bundle) : root
        return start.appendingPathComponent("steamapps/content/app_431960/depot_431961", isDirectory: true)
    }

    /// Writes the parts of depot 431961 that matter: assets, one stock wallpaper, and things the
    /// library has no use for. With `logEnd`, `content_log.txt` says that the update of the app
    /// finished after the files were written (the positive end signal for the base).
    @discardableResult
    func makeBaseDepot(bundleInternal: Bool = false, withShaders: Bool = true, logEnd: Bool = true) -> URL {
        let depot = baseDepotFolder(bundleInternal: bundleInternal)
        if withShaders {
            write("// shader\nvoid main() {}\n", to: depot.appendingPathComponent("assets/shaders/genericimage2.frag"))
        }
        write("{\"passes\": []}", to: depot.appendingPathComponent("assets/materials/util/solidlayer.json"))
        makeSceneItem(at: depot.appendingPathComponent("projects/defaultprojects/sunset"), title: "Sunset")
        makeVideoItem(at: depot.appendingPathComponent("projects/defaultprojects/waves"), title: "Waves")
        write(Data(repeating: 0x4D, count: 2048), to: depot.appendingPathComponent("bin/wallpaper32.exe"))
        write(Data(repeating: 0x4D, count: 512), to: depot.appendingPathComponent("launcher.exe"))
        if logEnd {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            writeLog("content_log.txt", "[\(formatter.string(from: Date().addingTimeInterval(1)))] AppID 431960 finished update, 1 mounted depots (BuildID 1)\n")
        }
        return depot
    }

    func writeLibraryFolders(_ extra: [URL] = []) {
        var text = "\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"\(root.path)\"\n\t\t\"apps\"\n\t\t{\n\t\t}\n\t}\n"
        for (index, url) in extra.enumerated() {
            text += "\t\"\(index + 1)\"\n\t{\n\t\t\"path\"\t\t\"\(url.path)\"\n\t}\n"
        }
        text += "}\n"
        write(text, to: root.appendingPathComponent("steamapps/libraryfolders.vdf"))
    }

    /// The Workshop manifest with the given installed items (id to size).
    func writeManifest(installed: [String: Int]) {
        var text = "\"AppWorkshop\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"SizeOnDisk\"\t\t\"1\"\n\t\"NeedsUpdate\"\t\t\"0\"\n\t\"NeedsDownload\"\t\t\"0\"\n\t\"WorkshopItemsInstalled\"\n\t{\n"
        for (id, size) in installed.sorted(by: { $0.key < $1.key }) {
            text += "\t\t\"\(id)\"\n\t\t{\n\t\t\t\"size\"\t\t\"\(size)\"\n\t\t\t\"timeupdated\"\t\t\"1700000000\"\n\t\t\t\"manifest\"\t\t\"123\"\n\t\t}\n"
        }
        text += "\t}\n\t\"WorkshopItemDetails\"\n\t{\n"
        for (id, _) in installed.sorted(by: { $0.key < $1.key }) {
            text += "\t\t\"\(id)\"\n\t\t{\n\t\t\t\"manifest\"\t\t\"123\"\n\t\t\t\"subscribedby\"\t\t\"99999999\"\n\t\t}\n"
        }
        text += "\t}\n}\n"
        write(text, to: root.appendingPathComponent("steamapps/workshop/appworkshop_431960.acf"))
    }

    func writeLog(_ name: String, _ text: String) {
        write(text, to: root.appendingPathComponent("logs/\(name)"))
    }

    /// A bridge that looks at this tree as if `later` seconds had passed since the files were written.
    func bridge(later: Double = 120, quiet: Double = 60, longQuiet: Double = 900) -> SteamBridge {
        var policy = SteamBridge.Policy()
        policy.quietSeconds = quiet
        policy.longQuietSeconds = longQuiet
        return SteamBridge(steamRoot: root, policy: policy, now: { Date().addingTimeInterval(later) })
    }

    /// Store options that treat this tree as the Steam folder and report plenty of free space.
    func storeOptions(free: Int64? = nil, floor: Int64? = nil) -> LibraryStore.Options {
        var options = LibraryStore.Options()
        options.steamGate = SteamGate(steamRoot: root)
        if let free { options.freeSpace = { _ in free } }
        if let floor { options.minimumFreeBytes = floor }
        return options
    }
}

/// A store in a scratch folder. Free space is reported as plentiful unless a test says otherwise.
func makeStore(_ scratch: Scratch, name: String = "library", options: LibraryStore.Options? = nil) throws -> LibraryStore {
    var chosen = options ?? LibraryStore.Options()
    if options == nil { chosen.freeSpace = { _ in 500 * ByteCount.gibibyte } }
    return try LibraryStore(root: scratch.sub(name), options: chosen)
}

// MARK: A stub for the Steam Web API

/// Answers the requests of one test. Every server has its own host name, so tests that run at the
/// same time do not see each other's requests. No request leaves the process.
final class StubServer: @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()

        static func json(_ text: String, status: Int = 200) -> Reply {
            Reply(status: status, headers: ["Content-Type": "application/json"], body: Data(text.utf8))
        }
    }

    struct Request: Sendable {
        var url: URL
        var method: String
        var headers: [String: String]
        var body: String
        /// The decoded form fields of the body, in order.
        var fields: [(name: String, value: String)] {
            body.split(separator: "&").map { pair in
                let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
                return (parts.first ?? "", parts.count > 1 ? parts[1] : "")
            }
        }
    }

    let host: String
    private let lock = NSLock()
    private var recorded: [Request] = []
    private var sleeps: [Double] = []
    private var handler: @Sendable (Request, Int) -> Reply

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [String: StubServer] = [:]

    init(handler: @escaping @Sendable (Request, Int) -> Reply) {
        host = "stub-\(UUID().uuidString.prefix(8).lowercased()).steamusercontent.com"
        self.handler = handler
        StubServer.registryLock.withLock { StubServer.registry[host] = self }
    }

    deinit {
        let host = self.host
        StubServer.registryLock.withLock { StubServer.registry[host] = nil }
    }

    static func server(for host: String?) -> StubServer? {
        guard let host else { return nil }
        return registryLock.withLock { registry[host] }
    }

    var requests: [Request] { lock.withLock { recorded } }
    var recordedSleeps: [Double] { lock.withLock { sleeps } }

    func answer(_ request: Request) -> Reply {
        let number: Int = lock.withLock {
            recorded.append(request)
            return recorded.count
        }
        return handler(request, number)
    }

    func recordSleep(_ seconds: Double) {
        lock.withLock { sleeps.append(seconds) }
    }

    /// A client configuration that sends everything to this server and never really waits.
    func configuration() -> WorkshopClient.Configuration {
        var configuration = WorkshopClient.Configuration()
        configuration.apiBase = "https://\(host)"
        configuration.pacingSeconds = 0
        configuration.makeSessionConfiguration = { _ in
            let session = URLSessionConfiguration.ephemeral
            session.protocolClasses = [StubProtocol.self]
            return session
        }
        configuration.sleep = { [weak self] seconds in
            if seconds > 0 { self?.recordSleep(seconds) }
        }
        return configuration
    }
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    // Every request of a test session ends here; one for a host no test registered is refused,
    // so nothing can reach the network by accident.
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let server = StubServer.server(for: url.host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            let size = 4096
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let count = stream.read(buffer, maxLength: size)
                if count <= 0 { break }
                body.append(buffer, count: count)
            }
            stream.close()
        }
        let reply = server.answer(StubServer.Request(url: url, method: request.httpMethod ?? "GET",
                                                     headers: request.allHTTPHeaderFields ?? [:], body: String(decoding: body, as: UTF8.self)))
        guard let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        // A redirect is handed to the session the way the HTTP loader does it, so that the
        // session's delegate decides whether it is followed.
        if (300..<400).contains(reply.status), let location = reply.headers["Location"], let target = URL(string: location, relativeTo: url)?.absoluteURL {
            var next = request
            next.url = target
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// One entry of a `GetPublishedFileDetails` reply, in the shape the live API returned on
/// 2026-11-18 (sizes as strings, tags as objects). The values are made up.
func detailsEntry(id: String, title: String, size: Int, tags: [String], preview: String? = nil, creatorApp: Int = 431960, consumerApp: Int = 431960) -> String {
    let tagObjects = tags.map { "{\"tag\": \(jsonString($0))}" }.joined(separator: ", ")
    return """
        {"publishedfileid": "\(id)", "result": 1, "creator": "76561190000000001", "creator_app_id": \(creatorApp), "consumer_app_id": \(consumerApp),
         "filename": "", "file_size": "\(size)", "file_url": "", "hcontent_file": "1", "preview_url": \(jsonString(preview ?? "")),
         "hcontent_preview": "2", "title": \(jsonString(title)), "description": \(jsonString("About " + title)),
         "time_created": 1600000000, "time_updated": 1650000000, "visibility": 0, "banned": 0, "ban_reason": "",
         "subscriptions": 10, "favorited": 2, "lifetime_subscriptions": 20, "lifetime_favorited": 3, "views": 100, "tags": [\(tagObjects)]}
        """
}

func detailsReply(_ entries: [String]) -> String {
    "{\"response\": {\"result\": 1, \"resultcount\": \(entries.count), \"publishedfiledetails\": [\(entries.joined(separator: ", "))]}}"
}

func goneEntry(id: String) -> String { "{\"publishedfileid\": \"\(id)\", \"result\": 9}" }

/// The ids a `GetPublishedFileDetails` request asked for, in order.
func requestedIDs(_ request: StubServer.Request) -> [String] {
    request.fields.filter { $0.name.hasPrefix("publishedfileids[") }.map(\.value)
}
