import Foundation
import LibraryKit
import Testing
@testable import DriftglassCore

// Everything the library tests need in place of the outside world: a library in a throw-away
// folder, a fake Steam tree, a scripted free-space reading and a stub in place of the Steam Web
// API. No test reads the real Steam folder or sends a request to the network.

/// The free space the store is told about. A reading can be held: the library asks for the free
/// space in the middle of an import, so holding the answer holds an import where a test wants it.
final class SpaceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 100 << 30
    private var gate: DispatchSemaphore?
    private var waitingReaders = 0
    private var readings = 0
    /// Added to the free space after every reading (a disk whose free space moves by itself).
    private var driftPerReading: Int64 = 0

    var free: Int64 {
        get {
            let held: DispatchSemaphore? = lock.withLock {
                if gate != nil { waitingReaders += 1 }
                return gate
            }
            held?.wait()
            return lock.withLock {
                readings += 1
                let now = value
                value += driftPerReading
                return now
            }
        }
        set { lock.withLock { value = newValue } }
    }

    var drift: Int64 {
        get { lock.withLock { driftPerReading } }
        set { lock.withLock { driftPerReading = newValue } }
    }

    /// From now on a reading waits until `release()`.
    func hold() { lock.withLock { gate = DispatchSemaphore(value: 0); waitingReaders = 0 } }
    /// True once a reading is waiting.
    var isHolding: Bool { lock.withLock { gate != nil && waitingReaders > 0 } }

    func release() {
        lock.withLock {
            for _ in 0..<waitingReaders { gate?.signal() }
            gate = nil
            waitingReaders = 0
        }
    }

    /// Waits (off the main actor's time: by short sleeps) until an import has reached the reading.
    func waitUntilHolding() async -> Bool {
        for _ in 0..<400 where !isHolding { try? await Task.sleep(nanoseconds: 10_000_000) }
        return isHolding
    }
}

/// Answers the Web API requests of one test. Every stub has a host name of its own, so tests that
/// run at the same time do not see each other's requests.
final class WebStub: @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var body = Data()
        /// Fail the way a request does without a network.
        var offline = false

        static func json(_ object: Any) -> Reply {
            Reply(body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
        }
    }

    struct Request: Sendable {
        var method: String
        var path: String
        var host: String
        /// The ids of the form body, in the order of their index.
        var ids: [String]
    }

    let host = "stub-\(UUID().uuidString.prefix(8).lowercased()).steamusercontent.com"
    private let lock = NSLock()
    private var recorded: [Request] = []
    private var handler: @Sendable (Request) -> Reply
    private var isOffline = false

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [String: WebStub] = [:]

    init(handler: @escaping @Sendable (Request) -> Reply) {
        self.handler = handler
        WebStub.registryLock.withLock { WebStub.registry[host] = self }
    }

    deinit {
        let host = self.host
        WebStub.registryLock.withLock { WebStub.registry[host] = nil }
    }

    static func stub(for host: String?) -> WebStub? {
        guard let host else { return nil }
        return registryLock.withLock { registry[host] }
    }

    var requests: [Request] { lock.withLock { recorded } }

    var offline: Bool {
        get { lock.withLock { isOffline } }
        set { lock.withLock { isOffline = newValue } }
    }

    func answer(_ request: Request) -> Reply {
        let offline: Bool = lock.withLock {
            recorded.append(request)
            return isOffline
        }
        return offline ? Reply(offline: true) : handler(request)
    }

    /// A client configuration that sends everything to this stub and never really waits.
    func configuration() -> WorkshopClient.Configuration {
        var configuration = WorkshopClient.Configuration()
        configuration.apiBase = "https://\(host)"
        configuration.pacingSeconds = 0
        configuration.sleep = { _ in }
        configuration.makeSessionConfiguration = { _ in
            let session = URLSessionConfiguration.ephemeral
            session.protocolClasses = [WebStubProtocol.self]
            return session
        }
        return configuration
    }

    /// One entry of a `GetPublishedFileDetails` reply in the shape of the live API.
    static func details(id: String, title: String, size: Int64, tags: [String], previewHost: String? = nil) -> [String: Any] {
        var entry: [String: Any] = ["publishedfileid": id, "result": 1, "creator_app_id": 431960, "consumer_app_id": 431960,
                                    "file_size": String(size), "title": title, "description": "About \(title)",
                                    "time_created": 1_600_000_000, "time_updated": 1_650_000_000, "visibility": 0, "banned": 0,
                                    "tags": tags.map { ["tag": $0] }]
        if let previewHost { entry["preview_url"] = "https://\(previewHost)/ugc/\(id)/preview/" }
        return entry
    }

    static func detailsReply(_ entries: [[String: Any]]) -> Reply {
        .json(["response": ["result": 1, "resultcount": entries.count, "publishedfiledetails": entries]])
    }

    static func collectionReply(id: String, children: [String]) -> Reply {
        let list = children.enumerated().map { index, child in ["publishedfileid": child, "sortorder": index + 1, "filetype": 0] as [String: Any] }
        return .json(["response": ["result": 1, "resultcount": 1, "collectiondetails": [["publishedfileid": id, "result": 1, "children": list] as [String: Any]]]])
    }

    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 7, count: 64)
}

final class WebStubProtocol: URLProtocol, @unchecked Sendable {
    // Every request of a test session ends here; one for a host no test registered is refused.
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let stub = WebStub.stub(for: url.host) else {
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
        var ids: [(Int, String)] = []
        for pair in String(decoding: body, as: UTF8.self).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
            guard parts.count == 2, parts[0].hasPrefix("publishedfileids["), let index = Int(parts[0].dropFirst(17).dropLast()) else { continue }
            ids.append((index, parts[1]))
        }
        let reply = stub.answer(WebStub.Request(method: request.httpMethod ?? "GET", path: url.path, host: url.host ?? "",
                                                ids: ids.sorted { $0.0 < $1.0 }.map(\.1)))
        if reply.offline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: [:]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// The clock the library and the window are given: the real time, moved on by `advance`.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var offset: TimeInterval = 0

    var now: Date { lock.withLock { Date().addingTimeInterval(offset) } }
    func advance(_ seconds: TimeInterval) { lock.withLock { offset += seconds } }
}

/// A library in a sandbox with a fake Steam tree beside it.
/// What the catalogue of the tab «Мастерская» asks through, for files that do not import LibraryKit.
typealias TestCatalogTransport = any LibraryKit.WorkshopTransport

/// A yes or no that a test can change while the library reads it (whether a Steam client runs).
final class FlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var flag: Bool

    init(_ value: Bool = false) { flag = value }

    var value: Bool {
        get { lock.withLock { flag } }
        set { lock.withLock { flag = newValue } }
    }
}

struct LibraryWorld {
    let sandbox: Sandbox
    let space = SpaceBox()
    let clock = TestClock()
    let service: LibraryService
    /// Whether a Steam client "runs" (increment 11): never the real process table.
    let steamRunning = FlagBox()

    /// `catalog`: what the catalogue of the tab «Мастерская» asks through; without one every
    /// request of it fails in memory. Nothing a test does can reach the network.
    init(sandbox: Sandbox, web: WebStub? = nil, catalog: TestCatalogTransport? = nil) {
        self.sandbox = sandbox
        var environment = LibraryEnvironment(libraryRoot: sandbox.root.appendingPathComponent("library", isDirectory: true),
                                             steamRoot: sandbox.root.appendingPathComponent("steam", isDirectory: true))
        let space = self.space
        environment.freeSpace = { _ in space.free }
        let clock = self.clock
        environment.now = { clock.now }
        if let web {
            environment.workshop = web.configuration()
        } else {
            // No stub: every request ends in the stub protocol, which refuses a host no test
            // registered. Nothing a test does can reach the network.
            environment.workshop.pacingSeconds = 0
            environment.workshop.sleep = { _ in }
            environment.workshop.makeSessionConfiguration = { _ in
                let session = URLSessionConfiguration.ephemeral
                session.protocolClasses = [WebStubProtocol.self]
                return session
            }
        }
        let steamRunning = self.steamRunning
        environment.steamIsRunning = { steamRunning.value }
        environment.catalogTransport = catalog ?? WorkshopMemoryTransport(pages: [:])
        service = LibraryService(environment: environment)
    }

    /// Puts Workshop ids on the wanted list "manual", as an imported text file would.
    func want(_ id: String, title: String? = nil) throws {
        _ = try service.store().saveWantedList(name: "manual", kind: .custom, source: nil, declaredTotal: nil,
                                               entries: [WantedEntry(workshopID: id, title: title)], append: true)
    }

    /// The history of applied wallpapers, newest first.
    func history() throws -> [(key: String, display: String?)] {
        try service.store().history(limit: 50).map { ($0.itemKey, $0.display) }
    }

    func removeBase() throws {
        try service.store().removeBase()
    }

    var libraryRoot: URL { service.environment.libraryRoot }
    var steamRoot: URL { service.environment.steamRoot }

    /// What a Workshop item says about itself: a folder named with digits stands for a published
    /// item here, and those name their id in `project.json`. (The window takes a folder name for a
    /// Workshop id only when the item agrees; `personalItem` makes one that does not.)
    static func workshopID(of folder: URL) -> String? {
        let name = folder.lastPathComponent
        return !name.isEmpty && name.allSatisfy({ $0.isASCII && $0.isNumber }) ? name : nil
    }

    /// A video wallpaper as a folder with `project.json`.
    @discardableResult
    func videoItem(_ relative: String, title: String, tags: [String] = ["Video"], bytes: Int = 2048) throws -> URL {
        let folder = try sandbox.folder(relative)
        var project: [String: Any] = ["type": "video", "file": "loop.mp4", "title": title, "tags": tags]
        if let id = LibraryWorld.workshopID(of: folder) { project["workshopid"] = id }
        try JSONSerialization.data(withJSONObject: project, options: [.sortedKeys]).write(to: folder.appendingPathComponent("project.json"))
        try Data(repeating: 0x5A, count: bytes).write(to: folder.appendingPathComponent("loop.mp4"))
        return folder
    }

    /// A video wallpaper the owner made himself: its `project.json` names no Workshop id,
    /// whatever its folder is called.
    @discardableResult
    func personalItem(_ relative: String, title: String) throws -> URL {
        let folder = try sandbox.folder(relative)
        let project: [String: Any] = ["type": "video", "file": "loop.mp4", "title": title]
        try JSONSerialization.data(withJSONObject: project, options: [.sortedKeys]).write(to: folder.appendingPathComponent("project.json"))
        try Data(repeating: 0x5A, count: 2048).write(to: folder.appendingPathComponent("loop.mp4"))
        return folder
    }

    @discardableResult
    func sceneItem(_ relative: String, title: String) throws -> URL {
        let folder = try sandbox.folder(relative)
        var project: [String: Any] = ["type": "scene", "file": "scene.json", "title": title, "tags": ["Scene"]]
        if let id = LibraryWorld.workshopID(of: folder) { project["workshopid"] = id }
        try JSONSerialization.data(withJSONObject: project, options: [.sortedKeys]).write(to: folder.appendingPathComponent("project.json"))
        try Data("{\"objects\": []}".utf8).write(to: folder.appendingPathComponent("scene.json"))
        return folder
    }

    /// A web wallpaper that declares a property of every kind, in the layout of Wallpaper Engine.
    static let webProject = #"""
    {"type":"web","file":"index.html","title":"Страница","general":{
      "localization":{"en-us":{"ui_scheme":"Scheme colour"}},
      "properties":{
        "schemecolor":{"order":0,"text":"ui_scheme","type":"color","value":"0.05 0.08 0.16"},
        "speed":{"order":1,"text":"Speed","type":"slider","fraction":true,"min":0,"max":10,"value":2},
        "count":{"order":2,"text":"Dots","type":"slider","min":1,"max":400,"value":60},
        "trails":{"order":3,"text":"Trails","type":"bool","value":true},
        "shape":{"order":4,"text":"Shape","type":"combo","value":"circle",
                 "options":[{"label":"Circle","value":"circle"},{"label":"Square","value":"square"}]},
        "quality":{"order":5,"text":"Quality","type":"combo","value":2,
                   "options":[{"label":"Low","value":1},{"label":"Normal","value":2},{"label":"High","value":3}]},
        "caption":{"order":6,"text":"Caption","type":"textinput","value":"Driftglass"},
        "details":{"order":7,"text":"<b>Display</b>"},
        "backdrop":{"order":8,"text":"Backdrop picture","type":"file","value":""},
        "strange":{"order":9,"text":"Strange","type":"hologram","value":7}
      }}}
    """#

    @discardableResult
    func webItem(_ relative: String, project: String = LibraryWorld.webProject) throws -> URL {
        let folder = try sandbox.folder(relative)
        var project = project
        if let id = LibraryWorld.workshopID(of: folder), let brace = project.firstIndex(of: "{"), !project.contains("\"workshopid\"") {
            project.insert(contentsOf: "\"workshopid\":\"\(id)\",", at: project.index(after: brace))
        }
        try Data(project.utf8).write(to: folder.appendingPathComponent("project.json"))
        try Data("<html></html>".utf8).write(to: folder.appendingPathComponent("index.html"))
        return folder
    }

    /// A Workshop item as the Steam client downloads it.
    @discardableResult
    func steamItem(_ id: String, title: String, agedSeconds: Double = 7200) throws -> URL {
        let folder = try videoItem("steam/steamapps/workshop/content/431960/\(id)", title: title)
        age(folder, seconds: agedSeconds)
        return folder
    }

    /// The parts of depot 431961 that matter, with one stock wallpaper (and, with `extraGroup`,
    /// one more in a group of its own).
    @discardableResult
    func steamBaseDepot(agedSeconds: Double = 7200, extraGroup: Bool = false) throws -> URL {
        let depot = "steam/steamapps/content/app_431960/depot_431961"
        try sandbox.file(depot + "/assets/shaders/genericimage2.frag", "void main() {}")
        try videoItem(depot + "/projects/defaultprojects/waves", title: "Stock waves")
        if extraGroup { try videoItem(depot + "/projects/extras/rain", title: "Stock rain") }
        try sandbox.file(depot + "/bin/wallpaper32.exe", "MZ")
        let folder = sandbox.root.appendingPathComponent(depot, isDirectory: true)
        age(folder, seconds: agedSeconds)
        return folder
    }

    /// What Steam writes when an update of the application has ended.
    func logDepotEnd() throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        try sandbox.file("steam/logs/content_log.txt",
                         "[\(formatter.string(from: Date().addingTimeInterval(1)))] AppID 431960 finished update, 1 mounted depots (BuildID 1)\n")
    }

    /// Makes a folder look untouched for `seconds`.
    func age(_ folder: URL, seconds: Double) {
        let date = Date().addingTimeInterval(-seconds)
        if let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let url as URL in walker {
                try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            }
        }
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.path)
    }

    /// Names, sizes and times of everything below a folder.
    func fingerprint(_ folder: URL) -> [String] {
        var lines: [String] = []
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                                          options: [.producesRelativePathURLs]) else { return [] }
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            lines.append("\(url.relativePath) \(values?.fileSize ?? -1) \(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)")
        }
        return lines.sorted()
    }

    func entries(_ filter: LibraryFilter = LibraryFilter()) throws -> [LibraryEntry] {
        try service.snapshot(filter: filter).entries
    }
}
