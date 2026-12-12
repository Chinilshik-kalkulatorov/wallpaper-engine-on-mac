import AppKit
import DriftglassCore
import ImageIO
import LibraryKit
import WebKit

/// A yes or no the steps of the self-test change while the library reads it.
/// The clock of a self-test run's library: the real time, moved on by the script where the
/// library waits for time to pass (a subscription the Steam client dropped is believed only at a
/// second look ten seconds, or for an emptied list ten minutes, after the first).
final class SelfTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var offset: TimeInterval = 0

    var now: Date { lock.withLock { Date().addingTimeInterval(offset) } }
    func advance(_ seconds: TimeInterval) { lock.withLock { offset += seconds } }
    /// Back to the real time.
    func reset() { lock.withLock { offset = 0 } }
}

final class SelfTestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var value: Bool {
        get { lock.withLock { flag } }
        set { lock.withLock { flag = newValue } }
    }
}

// What the self-test puts in place of the outside world: a library in its throw-away directory, a
// fake Steam tree it writes itself, a free-space reading it can script, and canned replies in
// place of the Steam Web API. A self-test run never reads the real Steam folder and never sends a
// request to the network.

/// The free space the library is told about during a self-test. A reading can be held: the
/// library asks for the free space in the middle of an import, so holding the answer holds an
/// import where the self-test wants it.
final class ScriptedSpace: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 100 << 30
    private var gate: DispatchSemaphore?
    private var waitingReaders = 0

    var free: Int64 {
        get {
            let held: DispatchSemaphore? = lock.withLock {
                if gate != nil { waitingReaders += 1 }
                return gate
            }
            held?.wait()
            return lock.withLock { value }
        }
        set { lock.withLock { value = newValue } }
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
}

@MainActor
enum SelfTestWorld {
    static let space = ScriptedSpace()
    /// Increment 11: the Steam client of a self-test run (it exists only as this answer).
    static let steamRunning = SelfTestFlag()
    /// The library's clock of a self-test run.
    static let clock = SelfTestClock()
    /// The Workshop of a self-test run: invented files in Steam's page shapes, in memory.
    static let workshop = WorkshopStandIn(files: SelfTestWorld.workshopFiles, picture: SelfTestWorld.picture(.systemTeal, .systemPurple))

    /// 70 invented files: three pages of the default query, with one approved file in five, a
    /// preset, a video and one file rated 18+.
    static var workshopFiles: [WorkshopBrowseItem] {
        (1...70).map { number -> WorkshopBrowseItem in
            var tags = ["Scene", "Everyone", "Wallpaper", ["Nature", "Anime", "Abstract", "Game"][number % 4], "1920 x 1080"]
            if number % 5 == 0 { tags.append("Approved") }
            if number == 4 { tags = ["Video", "Everyone", "Wallpaper", "Relaxing", "3840 x 2160", "Audio responsive"] }
            if number == 6 { tags = ["Scene", "Everyone", "Preset", "Nature", "1920 x 1080"] }
            if number == 9 { tags = ["Scene", "Mature", "Wallpaper", "Anime", "1920 x 1080"] }
            let title = number == 2 ? "Selftest: ночная гавань" : (number == 6 ? "Selftest: пресет гавани" : "Selftest: мастерская \(number)")
            return WorkshopStandIn.file(String(2_930_000_000 + number), title, tags: tags, size: Int64(number) * 1_300_000, stars: Double(number % 6), votes: Int64(number * 11))
        }
    }
    static let webHost = "selftest.steamusercontent.com"

    static func steamRoot(paths: AppPaths) -> URL {
        paths.supportDirectory.appendingPathComponent("fake-steam", isDirectory: true)
    }

    /// `liveWorkshop`: the look at the real Workshop pages by hand (`SelfTest.workshopVariable`).
    /// The library and the Steam tree stay throw-away ones; only the keyless Web API is the real
    /// one, asked with a Workshop id and a generic client name as in a normal run.
    static func environment(paths: AppPaths, liveWorkshop: Bool = false) -> LibraryEnvironment {
        var environment = LibraryEnvironment(libraryRoot: paths.libraryRoot, steamRoot: steamRoot(paths: paths))
        let space = SelfTestWorld.space
        environment.freeSpace = { _ in space.free }
        // Increment 11: whether a Steam client "runs" is the script's to say, never the process
        // table's; and the catalogue of the tab «Мастерская» asks a Workshop in memory.
        let steamRunning = SelfTestWorld.steamRunning
        environment.steamIsRunning = { steamRunning.value }
        let clock = SelfTestWorld.clock
        environment.now = { clock.now }
        if liveWorkshop { return environment }
        environment.catalogTransport = workshop.transport
        // 1.1.0: the catalogue keeps pages and pictures on disk, in the run's own folder.
        environment.catalogConfiguration.diskCache = WorkshopDiskCache(directory: paths.workshopCacheDirectory)
        environment.workshop.apiBase = "https://\(webHost)"
        environment.workshop.pacingSeconds = 0
        environment.workshop.sleep = { _ in }
        environment.workshop.makeSessionConfiguration = { _ in
            let session = URLSessionConfiguration.ephemeral
            session.protocolClasses = [SelfTestWeb.self]
            return session
        }
        SelfTestWeb.install(previews: [
            "9001": picture(.systemOrange, .systemPink), "9002": picture(.systemGreen, .systemTeal),
            "9005": picture(.systemIndigo, .black), "9006": picture(.systemBlue, .systemTeal),
            "9101": picture(.systemYellow, .systemBlue), "9102": picture(.systemGray, .systemBlue),
        ])
        return environment
    }

    /// A small PNG with a gradient, standing in for a Workshop preview.
    static func picture(_ first: NSColor, _ second: NSColor) -> Data {
        let size = NSSize(width: 320, height: 180)
        let image = NSImage(size: size, flipped: false) { rect in
            NSGradient(starting: first, ending: second)?.draw(in: rect, angle: 35)
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return Data() }
        return png
    }

    /// An animated GIF: a bar that moves across a coloured field, frame by frame.
    static func animation(frames: Int, hue: CGFloat) -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, frames, nil) else { return Data() }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let width = 320, height = 180
        for index in 0..<frames {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Data() }
            let share = CGFloat(index) / CGFloat(max(1, frames - 1))
            context.setFillColor(NSColor(calibratedHue: hue, saturation: 0.75, brightness: 0.35 + 0.4 * share, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(x: Int(share * CGFloat(width - 40)), y: 60, width: 40, height: 60))
            guard let image = context.makeImage() else { return Data() }
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.06]] as CFDictionary)
        }
        return CGImageDestinationFinalize(destination) ? data as Data : Data()
    }

    /// A video wallpaper whose preview is an animated `preview.gif`, as many Workshop items ship it.
    static func makeAnimatedItem(_ name: String, title: String, hue: CGFloat, clip: URL, in folder: URL) -> URL {
        let item = folder.appendingPathComponent(name, isDirectory: true)
        let project: [String: Any] = ["type": "video", "file": "loop.mp4", "title": title, "preview": "preview.gif", "tags": ["Video", "Selftest"]]
        write((try? JSONSerialization.data(withJSONObject: project, options: [.sortedKeys])) ?? Data(), item.appendingPathComponent("project.json"))
        write((try? Data(contentsOf: clip)) ?? Data(repeating: 0, count: 64), item.appendingPathComponent("loop.mp4"))
        write(animation(frames: 14, hue: hue), item.appendingPathComponent("preview.gif"))
        return item
    }

    // MARK: The fake Steam tree

    private static func write(_ data: Data, _ url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    /// A downloaded Workshop item in the layout of the Steam client: a video wallpaper with a real clip.
    @discardableResult
    static func makeWorkshopItem(_ id: String, title: String, clip: URL, paths: AppPaths) -> URL {
        let folder = steamRoot(paths: paths).appendingPathComponent("steamapps/workshop/content/431960/\(id)", isDirectory: true)
        let project: [String: Any] = ["type": "video", "file": "loop.mp4", "title": title, "preview": "preview.png",
                                      "tags": ["Video", "Selftest"], "workshopid": id]
        write((try? JSONSerialization.data(withJSONObject: project, options: [.sortedKeys])) ?? Data(), folder.appendingPathComponent("project.json"))
        write((try? Data(contentsOf: clip)) ?? Data(repeating: 0, count: 64), folder.appendingPathComponent("loop.mp4"))
        write(picture(.systemPurple, .systemOrange), folder.appendingPathComponent("preview.png"))
        return folder
    }

    /// The parts of depot 431961 that matter: the assets folder and one stock wallpaper, plus
    /// files of the Windows program that the library must leave behind.
    @discardableResult
    static func makeBaseDepot(clip: URL, paths: AppPaths) -> URL {
        let depot = steamRoot(paths: paths).appendingPathComponent("steamapps/content/app_431960/depot_431961", isDirectory: true)
        write(Data("// shader\nvoid main() {}\n".utf8), depot.appendingPathComponent("assets/shaders/genericimage2.frag"))
        write(Data("{\"passes\": []}".utf8), depot.appendingPathComponent("assets/materials/util/solidlayer.json"))
        let stock = depot.appendingPathComponent("projects/defaultprojects/selftest-waves", isDirectory: true)
        write(Data(#"{"type":"video","file":"loop.mp4","title":"Selftest: стандартные волны","tags":["Video"]}"#.utf8), stock.appendingPathComponent("project.json"))
        write((try? Data(contentsOf: clip)) ?? Data(repeating: 0, count: 64), stock.appendingPathComponent("loop.mp4"))
        write(Data(repeating: 0x4D, count: 2048), depot.appendingPathComponent("bin/wallpaper32.exe"))
        return depot
    }

    /// Makes a folder look untouched for `seconds`.
    static func age(_ folder: URL, seconds: Double) {
        let date = Date().addingTimeInterval(-seconds)
        if let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let url as URL in walker {
                try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            }
        }
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.path)
    }

    /// What Steam writes into `content_log.txt` when an update of the application has ended.
    static func logDepotEnd(paths: AppPaths) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "[\(formatter.string(from: Date().addingTimeInterval(1)))] AppID 431960 finished update, 1 mounted depots (BuildID 1)\n"
        write(Data(line.utf8), steamRoot(paths: paths).appendingPathComponent("logs/content_log.txt"))
    }

    /// Names, sizes and modification times of everything below a folder: to see that an import
    /// left its source alone.
    static func fingerprint(_ folder: URL) -> [String] {
        var lines: [String] = []
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                                          options: [.producesRelativePathURLs]) else { return [] }
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            lines.append("/\(url.relativePath) \(values?.fileSize ?? -1) \(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)")
        }
        return lines.sorted()
    }
}

/// Answers the two Web API methods and the preview addresses from a small catalogue. Every request
/// of the self-test's session ends here; none reaches the network.
final class SelfTestWeb: URLProtocol, @unchecked Sendable {
    struct Entry {
        let title: String
        let size: Int64
        let tags: [String]
    }

    static let catalogue: [String: Entry] = [
        "9001": Entry(title: "Selftest: закат над морем", size: 2 << 20, tags: ["Video", "Everyone"]),
        "9002": Entry(title: "Selftest: туманный лес", size: 3 << 20, tags: ["Scene", "Nature"]),
        "9005": Entry(title: "Selftest: ночной город", size: 40 << 20, tags: ["Video"]),
        "9006": Entry(title: "Selftest: большой океан", size: 7 << 30, tags: ["Scene"]),
        "9101": Entry(title: "Selftest: маяк", size: 6 << 20, tags: ["Scene", "Everyone"]),
        "9102": Entry(title: "Selftest: дождь", size: 1 << 20, tags: ["Video"]),
        // Increment 9: the subscriptions of the synthetic Windows copy that are not downloaded.
        "8803": Entry(title: "Selftest: подписка с Windows 1", size: 1 << 20, tags: ["Video"]),
        "8804": Entry(title: "Selftest: подписка с Windows 2", size: 2 << 20, tags: ["Video"]),
        "8805": Entry(title: "Selftest: подписка с Windows 3", size: 3 << 20, tags: ["Video"]),
    ]
    /// The collection the self-test imports, and what it holds. 9003 is answered as "not found".
    static let collectionID = "900"
    static let collectionItems = ["9001", "9002", "9003"]
    /// The collection of the stub Workshop pages (the tab «Мастерская») and its two wallpapers.
    static let browserCollectionID = "910"
    static let browserCollectionTitle = "Selftest: подборка из Мастерской"
    static let browserItems = ["9101", "9102"]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var previews: [String: Data] = [:]
    nonisolated(unsafe) private static var isOffline = false
    nonisolated(unsafe) private static var log: [String] = []

    static func install(previews: [String: Data]) { lock.withLock { self.previews = previews } }

    /// While true every request fails the way it does without a network.
    static var offline: Bool {
        get { lock.withLock { isOffline } }
        set { lock.withLock { isOffline = newValue } }
    }

    /// "METHOD path" of every request so far.
    static var requests: [String] { lock.withLock { log } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func body() -> String {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            let size = 4096
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let count = stream.read(buffer, maxLength: size)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// The ids of a form body, in the order of their index.
    private func requestedIDs(_ body: String) -> [String] {
        var found: [(Int, String)] = []
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
            guard parts.count == 2, parts[0].hasPrefix("publishedfileids["), let index = Int(parts[0].dropFirst(17).dropLast()) else { continue }
            found.append((index, parts[1]))
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    private static func json(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let method = request.httpMethod ?? "GET"
        SelfTestWeb.lock.withLock { SelfTestWeb.log.append("\(method) \(url.path)") }
        if SelfTestWeb.offline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        var status = 200
        var data = Data()
        if method == "POST", url.path.contains("GetCollectionDetails") {
            let details = requestedIDs(body()).map { id -> [String: Any] in
                guard id == SelfTestWeb.collectionID || id == SelfTestWeb.browserCollectionID else { return ["publishedfileid": id, "result": 9] }
                let items = id == SelfTestWeb.collectionID ? SelfTestWeb.collectionItems : SelfTestWeb.browserItems
                let children = items.enumerated().map { index, child in
                    ["publishedfileid": child, "sortorder": index + 1, "filetype": 0] as [String: Any]
                }
                return ["publishedfileid": id, "result": 1, "children": children]
            }
            data = SelfTestWeb.json(["response": ["result": 1, "resultcount": details.count, "collectiondetails": details]])
        } else if method == "POST", url.path.contains("GetPublishedFileDetails") {
            let details = requestedIDs(body()).map { id -> [String: Any] in
                // A collection is a file of the Workshop application itself (766).
                if id == SelfTestWeb.browserCollectionID {
                    return ["publishedfileid": id, "result": 1, "creator_app_id": 766, "consumer_app_id": 431960, "file_size": "0",
                            "title": SelfTestWeb.browserCollectionTitle, "visibility": 0, "banned": 0, "tags": []]
                }
                guard let entry = SelfTestWeb.catalogue[id] else { return ["publishedfileid": id, "result": 9] }
                return ["publishedfileid": id, "result": 1, "creator_app_id": 431960, "consumer_app_id": 431960,
                        "file_size": String(entry.size), "preview_url": "https://\(url.host ?? "")/ugc/\(id)/preview/",
                        "title": entry.title, "description": "Запись самопроверки", "time_created": 1_600_000_000,
                        "time_updated": 1_650_000_000, "visibility": 0, "banned": 0,
                        "tags": entry.tags.map { ["tag": $0] }]
            }
            data = SelfTestWeb.json(["response": ["result": 1, "resultcount": details.count, "publishedfiledetails": details]])
        } else if method == "GET", url.path.hasPrefix("/ugc/") {
            let id = url.path.split(separator: "/").dropFirst().first.map(String.init) ?? ""
            if let picture = SelfTestWeb.lock.withLock({ SelfTestWeb.previews[id] }) {
                data = picture
            } else {
                status = 404
            }
        } else {
            status = 404
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// A stub of the public Workshop pages for the tab «Мастерская», served through a scheme of its
/// own: the same hosts and paths as the real site, no network. It records every request that
/// reaches it, so the self-test can see what the rule list let through and what it stopped.
@MainActor
final class SelfTestWorkshopSite: NSObject, WKURLSchemeHandler {
    static let scheme = "dgws"
    /// "host/path" of every request, in order.
    private(set) var requests: [String] = []

    func count(_ request: String) -> Int { requests.filter { $0 == request }.count }
    func saw(host: String) -> Bool { requests.contains { $0.hasPrefix(host + "/") } }

    private static let style = """
    body { margin: 0; padding: 22px 28px; background: #1b2838; color: #c6d4df; font: 14px -apple-system, sans-serif; }
    h1 { color: #ffffff; font-weight: 300; margin: 0 0 4px 0; }
    .sub { color: #66c0f4; margin: 0 0 18px 0; }
    .grid { display: flex; gap: 14px; margin-bottom: 18px; }
    .tile { display: block; width: 200px; padding: 8px; background: #16202d; border-radius: 4px; color: #ffffff; text-decoration: none; }
    .tile img { width: 200px; height: 112px; display: block; margin-bottom: 6px; background: #000000; }
    .big { width: 420px; height: 236px; display: block; margin: 12px 0; background: #000000; }
    a { color: #66c0f4; margin-right: 16px; }
    .button { display: inline-block; padding: 8px 18px; background: #5c7e10; color: #d2efa9; border-radius: 2px; text-decoration: none; }
    """

    private func page(title: String, body: String) -> String {
        """
        <!doctype html><html lang="ru"><head><meta charset="utf-8"><title>\(title)</title>
        <link rel="stylesheet" href="dgws://community.fastly.steamstatic.com/public/css/workshop.css"></head>
        <body>\(body)</body></html>
        """
    }

    private var home: String {
        page(title: "Мастерская Wallpaper Engine (заглушка)", body: """
        <h1>Мастерская Wallpaper Engine</h1><p class="sub">Заглушка самопроверки: самое популярное за неделю</p>
        <div class="grid">
          <a id="item" class="tile" href="/sharedfiles/filedetails/?id=9101"><img src="dgws://images.steamusercontent.com/ugc/9101/preview.png">Selftest: маяк</a>
          <a id="item2" class="tile" href="dgws://steamcommunity.com/sharedfiles/filedetails/?id=9102"><img src="dgws://images.steamusercontent.com/ugc/9102/preview.png">Selftest: дождь</a>
          <a id="collection" class="tile" href="/sharedfiles/filedetails/?id=910"><img src="dgws://images.steamusercontent.com/ugc/910/preview.png">Коллекция</a>
        </div>
        <p><a id="browse" href="/workshop/browse/?appid=431960&browsesort=trend&days=7">Все обои</a>
           <a id="signin" href="/login/home/?goto=app%2F431960%2Fworkshop%2F">Войти</a>
           <a id="steam" href="steam://url/CommunityFilePage/9101">Открыть в Steam</a>
           <a id="store" href="dgws://store.steampowered.com/app/431960/">Магазин</a>
           <a id="newwindow" target="_blank" href="/sharedfiles/filedetails/?id=9102">В новом окне</a>
           <a id="newwindow-outside" target="_blank" href="dgws://store.steampowered.com/app/431960/">Магазин в новом окне</a>
           <a id="open-script" href="#" onclick="window.open('/sharedfiles/filedetails/?id=9101'); return false;">Окно скриптом</a>
           <a id="download" download href="/workshop/browse/?appid=431960&file=1">Скачать</a>
           <a id="push-signin" href="#" onclick="history.pushState({}, '', '/login/home/'); return false;">Войти без перехода</a>
           <a id="push-outside" href="#" onclick="history.pushState({}, '', '/app/431960/discussions/'); return false;">Обсуждения без перехода</a></p>
        <img src="dgws://tracker.example.org/pixel.png" width="1" height="1" alt="">
        <img src="dgws://steamcommunity.com/login/pixel.png" width="1" height="1" alt="">
        <img src="dgws://steamcommunity.com/%6Cogin/pixel-escaped.png" width="1" height="1" alt="">
        <img src="dgws://steamcommunity.com/l%6Fgin/pixel-escaped.png" width="1" height="1" alt="">
        <iframe src="dgws://www.youtube.com/embed/selftest" width="10" height="10"></iframe>
        """)
    }

    private func item(_ id: String, title: String, collection: Bool) -> String {
        page(title: "Steam Workshop::\(title)", body: """
        <p class="sub">\(collection ? "Коллекция" : "Обои") Мастерской, заглушка самопроверки</p><h1>\(title)</h1>
        <img class="big" src="dgws://images.steamusercontent.com/ugc/\(id)/preview.png">
        <p><a id="subscribe" class="button" href="/login/home/?goto=sharedfiles%2Ffiledetails%2F%3Fid%3D\(id)">Подписаться</a>
           <a id="home" href="/app/431960/workshop/">К Мастерской</a></p>
        """)
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let host = (url.host ?? "").lowercased()
        var path = url.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        requests.append(host + path)
        var status = 200
        var type = "text/html; charset=utf-8"
        var data = Data()
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value ?? ""
        switch (host, path) {
        case ("steamcommunity.com", "/app/431960/workshop"):
            data = Data(home.utf8)
        case ("steamcommunity.com", "/sharedfiles/filedetails") where id == SelfTestWeb.browserCollectionID:
            data = Data(item(id, title: SelfTestWeb.browserCollectionTitle, collection: true).utf8)
        case ("steamcommunity.com", "/sharedfiles/filedetails") where SelfTestWeb.catalogue[id] != nil:
            data = Data(item(id, title: SelfTestWeb.catalogue[id]?.title ?? "", collection: false).utf8)
        case ("steamcommunity.com", "/workshop/browse"):
            data = Data(page(title: "Мастерская Wallpaper Engine: все обои (заглушка)", body: """
            <h1>Все обои</h1><p class="sub">Заглушка самопроверки</p>
            <p><a id="item" href="/sharedfiles/filedetails/?id=9101">Selftest: маяк</a><a id="home" href="/app/431960/workshop/">К Мастерской</a></p>
            """).utf8)
        case ("community.fastly.steamstatic.com", "/public/css/workshop.css"):
            type = "text/css; charset=utf-8"
            data = Data(SelfTestWorkshopSite.style.utf8)
        case ("images.steamusercontent.com", _):
            type = "image/png"
            data = path.contains("9101") ? SelfTestWorld.picture(.systemYellow, .systemBlue)
                : (path.contains("9102") ? SelfTestWorld.picture(.systemGray, .systemBlue) : SelfTestWorld.picture(.systemPurple, .systemTeal))
        default:
            // Nothing else should ever be asked for: the request is on record, and it gets a page
            // that says so.
            status = host == "steamcommunity.com" ? 404 : 200
            data = Data("<html><body>NOT EXPECTED: \(host)\(path)</body></html>".utf8)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": type, "Content-Length": String(data.count), "Cache-Control": "no-store"]) else {
            task.didFailWithError(URLError(.badServerResponse))
            return
        }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
