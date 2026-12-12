import Foundation
import ImageIO
import Testing
@testable import LibraryKit
import LibraryCLI

// The Workshop's speed (1.1.0): the first frame of a GIF, the disk cache, the two lanes of the
// transport, requests in flight shared, prefetch. Every page, picture and id here is invented and
// built by hand; no request leaves the process (`WorkshopMemoryTransport`, `StubServer`).

/// GIFs written byte by byte: 1 by 1 pixel frames whose image data decodes, and optional comment
/// blocks that make the file as large as a test needs.
enum GIFBytes {
    static let header: [UInt8] = Array("GIF89a".utf8) + [0x01, 0x00, 0x01, 0x00, 0x80, 0x00, 0x00] + [0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF]
    static func frame(localTable: Bool = false) -> [UInt8] {
        // Graphic control extension (delay 10), image descriptor, LZW code size, data, terminator.
        [0x21, 0xF9, 0x04, 0x00, 0x0A, 0x00, 0x00, 0x00]
            + [0x2C, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, localTable ? 0x80 : 0x00]
            + (localTable ? [0xFF, 0x00, 0x00, 0x00, 0x00, 0xFF] : [])
            + [0x02, 0x02, 0x44, 0x01, 0x00]
    }

    /// A comment extension of about `bytes` bytes in sub-blocks of 255.
    static func comment(_ bytes: Int) -> [UInt8] {
        var result: [UInt8] = [0x21, 0xFE]
        var left = bytes
        while left > 0 {
            let size = min(255, left)
            result.append(UInt8(size))
            result += [UInt8](repeating: 0x41, count: size)
            left -= size
        }
        return result + [0x00]
    }

    /// The file, and where its first frame ends.
    static func make(frames: Int = 3, padBefore: Int = 0, padBetween: Int = 0, localTable: Bool = false) -> (data: Data, frameZeroEnd: Int) {
        var bytes = header
        if padBefore > 0 { bytes += comment(padBefore) }
        bytes += frame(localTable: localTable)
        let end = bytes.count
        for _ in 1..<max(1, frames) {
            if padBetween > 0 { bytes += comment(padBetween) }
            bytes += frame(localTable: localTable)
        }
        bytes.append(0x3B)
        return (Data(bytes), end)
    }

    static func frameCount(_ data: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return 0 }
        return CGImageSourceGetCount(source)
    }
}

@Suite struct GIFFirstFrameTests {
    @Test func theWalkerFindsTheEndOfFrameZeroAndTheCutDecodesAsOneFrame() throws {
        for local in [false, true] {
            let gif = GIFBytes.make(frames: 3, padBefore: 600, padBetween: 300, localTable: local)
            #expect(GIFFirstFrame.scan(gif.data) == .complete(end: gif.frameZeroEnd))
            let cut = try #require(GIFFirstFrame.cut(gif.data))
            #expect(cut == gif.data.prefix(gif.frameZeroEnd) + [0x3B])
            #expect(GIFBytes.frameCount(gif.data) == 3 && GIFBytes.frameCount(cut) == 1)
            // Every shorter prefix needs more, and the prefix that ends exactly there is complete.
            for length in [0, 3, 6, 12, 13, 40, gif.frameZeroEnd - 1] {
                #expect(GIFFirstFrame.scan(gif.data.prefix(length)) == .needsMore, "prefix \(length)")
            }
            #expect(GIFFirstFrame.scan(gif.data.prefix(gif.frameZeroEnd)) == .complete(end: gif.frameZeroEnd))
        }
    }

    @Test func otherFilesAndBrokenGIFsAreToldApart() {
        #expect(GIFFirstFrame.scan(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) == .notGIF)
        #expect(GIFFirstFrame.scan(Data([0xFF, 0xD8, 0xFF, 0xE0])) == .notGIF)
        #expect(GIFFirstFrame.scan(Data("GIF8".utf8)) == .needsMore)
        #expect(GIFFirstFrame.scan(Data("GIF89x".utf8)) == .notGIF)
        #expect(GIFFirstFrame.scan(Data(GIFBytes.header + [0x3B])) == .malformed("the GIF ends before its first image"))
        guard case .malformed? = Optional(GIFFirstFrame.scan(Data(GIFBytes.header + [0x99]))) else {
            Issue.record("an unknown block is malformed")
            return
        }
        #expect(GIFFirstFrame.cut(Data(GIFBytes.header)) == nil)
    }
}

// MARK: The disk cache

struct DiskStage {
    let scratch = Scratch("wdc")
    let clock = TestClock()
    var folder: URL { scratch.url.appendingPathComponent("cache/workshop") }

    func cache(limits: WorkshopDiskCache.Limits = WorkshopDiskCache.Limits(), free: Int64 = 100 * 1024 * 1024 * 1024) -> WorkshopDiskCache {
        let clock = self.clock
        return WorkshopDiskCache(directory: folder, limits: limits, now: { clock.now }, freeSpace: { _ in free })
    }

    static func png(_ size: Int, mark: UInt8 = 1) -> WorkshopPicture {
        WorkshopPicture(data: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + [UInt8](repeating: mark, count: max(0, size - 8))), fileExtension: "png")
    }
}

@Suite struct WorkshopDiskCacheTests {
    @Test func pagesLiveInTheV1FolderReadableByTheOwnerAlone() throws {
        let stage = DiskStage()
        defer { stage.scratch.remove() }
        let cache = stage.cache()
        #expect(cache.root.path.hasSuffix("cache/workshop/v1"))
        #expect(WorkshopDiskCache.directory(inCacheDirectory: URL(fileURLWithPath: "/x/cache")).path == "/x/cache/workshop")
        cache.storePage(["a", "b"], key: "browse:one", kind: .browse)
        let held = try #require(cache.page(key: "browse:one", as: [String].self))
        #expect(held.value == ["a", "b"] && held.kind == .browse && held.storedAt == stage.clock.now)
        for folder in ["", "pages", "pictures", "previews"] {
            let mode = try FileManager.default.attributesOfItem(atPath: cache.root.appendingPathComponent(folder).path)[.posixPermissions] as? NSNumber
            #expect(mode?.intValue == 0o700, "\(folder)")
        }
        let file = cache.root.appendingPathComponent("pages/\(WorkshopDiskCache.hash("browse:one")).json")
        #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        // The value on disk is the parsed value, not a page of HTML.
        #expect(readText(file)?.contains("\"value\":[\"a\",\"b\"]") == true)
    }

    @Test func aPageGoesAfterItsUsableLifetimeAndABrokenFileIsDeleted() throws {
        let stage = DiskStage()
        defer { stage.scratch.remove() }
        let cache = stage.cache()
        cache.storePage(1, key: "b", kind: .browse)
        cache.storePage(2, key: "i", kind: .item)
        stage.clock.advance(86_400 - 1)
        #expect(cache.page(key: "b", as: Int.self)?.value == 1)
        stage.clock.advance(2)
        #expect(cache.page(key: "b", as: Int.self) == nil && cache.page(key: "i", as: Int.self)?.value == 2)
        #expect(!exists(cache.root.appendingPathComponent("pages/\(WorkshopDiskCache.hash("b")).json")))
        stage.clock.advance(7 * 86_400)
        #expect(cache.page(key: "i", as: Int.self) == nil)
        // A file that is not what it claims goes, and is asked again.
        cache.storePage(3, key: "x", kind: .author)
        let file = cache.root.appendingPathComponent("pages/\(WorkshopDiskCache.hash("x")).json")
        write("{\"key\":\"x\",\"kind\":\"author\",\"storedAt\":", to: file)
        #expect(cache.page(key: "x", as: Int.self) == nil && !exists(file))
        cache.storePage(4, key: "y", kind: .author)
        #expect(cache.page(key: "y", as: String.self) == nil)
    }

    @Test func picturesStayUntilUnusedTooLongAndABrokenOneGoes() throws {
        let stage = DiskStage()
        defer { stage.scratch.remove() }
        let cache = stage.cache()
        let picture = DiskStage.png(100)
        cache.storePicture(picture, address: "https://images.steamusercontent.com/ugc/1/A/?imw=200", kind: .tile)
        #expect(cache.picture(address: "https://images.steamusercontent.com/ugc/1/A/?imw=200", kind: .tile) == picture)
        #expect(cache.picture(address: "https://images.steamusercontent.com/ugc/1/A/?imw=200", kind: .preview) == nil)
        // Used within 30 days, it stays: every read is a use.
        stage.clock.advance(29 * 86_400)
        #expect(cache.picture(address: "https://images.steamusercontent.com/ugc/1/A/?imw=200", kind: .tile) != nil)
        stage.clock.advance(29 * 86_400)
        #expect(cache.picture(address: "https://images.steamusercontent.com/ugc/1/A/?imw=200", kind: .tile) != nil)
        stage.clock.advance(31 * 86_400)
        #expect(cache.picture(address: "https://images.steamusercontent.com/ugc/1/A/?imw=200", kind: .tile) == nil)
        // A preview goes after 7 days without use.
        cache.storePicture(picture, address: "p", kind: .preview)
        stage.clock.advance(8 * 86_400)
        #expect(cache.picture(address: "p", kind: .preview) == nil)
        // Bytes that are not the picture the name says are deleted.
        cache.storePicture(picture, address: "q", kind: .tile)
        let file = cache.root.appendingPathComponent("pictures/\(WorkshopDiskCache.hash("q")).png")
        write("<html>not a picture</html>", to: file)
        #expect(cache.picture(address: "q", kind: .tile) == nil && !exists(file))
        // Not an image at all is never written.
        cache.storePicture(WorkshopPicture(data: Data("text".utf8), fileExtension: "png"), address: "r", kind: .tile)
        #expect(cache.usage()["pictures"]?.files == 0)
    }

    @Test func overItsLimitTheLeastRecentlyUsedGoDownToEightyPercent() throws {
        let stage = DiskStage()
        defer { stage.scratch.remove() }
        var limits = WorkshopDiskCache.Limits()
        limits.pictureBytes = 3_000
        limits.writesBetweenTrims = 1
        let cache = stage.cache(limits: limits)
        for (index, name) in ["a", "b", "c"].enumerated() {
            cache.storePicture(DiskStage.png(1_000, mark: UInt8(index)), address: name, kind: .tile)
            stage.clock.advance(1)
        }
        #expect(cache.usage()["pictures"] == WorkshopDiskCache.Usage(files: 3, bytes: 3_000))
        // "a" is used again; "d" goes over the limit: "b" and then "c" go (target 2 400 bytes).
        #expect(cache.picture(address: "a", kind: .tile) != nil)
        stage.clock.advance(1)
        cache.storePicture(DiskStage.png(1_000, mark: 9), address: "d", kind: .tile)
        #expect(cache.usage()["pictures"] == WorkshopDiskCache.Usage(files: 2, bytes: 2_000))
        #expect(cache.picture(address: "a", kind: .tile) != nil && cache.picture(address: "d", kind: .tile) != nil)
        #expect(cache.picture(address: "b", kind: .tile) == nil && cache.picture(address: "c", kind: .tile) == nil)
        // The limits of the contract.
        let standard = WorkshopDiskCache.Limits()
        #expect(standard.pageBytes == 16 << 20 && standard.pictureBytes == 160 << 20 && standard.previewBytes == 64 << 20 && standard.total == 240 << 20)
        #expect(standard.minimumFreeBytes == 2 << 30 && standard.trimTarget == 0.8 && standard.writesBetweenTrims == 64)
    }

    @Test func nothingIsWrittenBelowTwoGibibytesFree() throws {
        let stage = DiskStage()
        defer { stage.scratch.remove() }
        let cache = stage.cache(free: 2 * 1024 * 1024 * 1024 - 1)
        cache.storePage("x", key: "k", kind: .browse)
        cache.storePicture(DiskStage.png(100), address: "a", kind: .tile)
        #expect(cache.usage().values.allSatisfy { $0.files == 0 })
        #expect(cache.page(key: "k", as: String.self) == nil)
        // An unknown free space counts as too little.
        let unknown = WorkshopDiskCache(directory: stage.folder, freeSpace: { _ in nil })
        unknown.storePage("x", key: "k", kind: .browse)
        #expect(unknown.page(key: "k", as: String.self) == nil)
    }
}

// MARK: The transport's lanes

/// Opens when the test says so; a sleep of the transport waits for it.
actor Latch {
    private var open = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if open { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        open = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
}

@Suite struct WorkshopLaneTests {
    typealias StartGate = WorkshopNetworkTransport.StartGate

    @Test func aPictureHostTakesSixAtATimeWithoutPacing() async throws {
        let clock = TestClock()
        let sleeps = SleepLog()
        let gate = StartGate(capacity: 6, interval: 0, now: { clock.now }, sleep: { sleeps.add($0); clock.advance($0) })
        let active = ActiveCounter()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<30 {
                group.addTask {
                    try await gate.acquire(priority: WorkshopRequest.Priority.visible.rawValue)
                    active.enter()
                    try await Task.sleep(for: .milliseconds(5))
                    active.leave()
                    await gate.release()
                }
            }
            try await group.waitForAll()
        }
        #expect(await gate.granted == 30 && active.peak <= 6 && active.peak >= 2)
        #expect(await gate.peakInFlight == 6)
        #expect(sleeps.all.isEmpty)
    }

    @Test func theMostUrgentWaitingRequestGoesFirst() async throws {
        let clock = TestClock()
        let latch = Latch()
        let gate = StartGate(capacity: Int.max, interval: 1, now: { clock.now }, sleep: { seconds in
            await latch.wait()
            clock.advance(seconds)
        })
        try await gate.acquire(priority: 0)
        let order = Recorder()
        var tasks: [Task<Void, Error>] = []
        for (name, priority) in [("revalidate", 3), ("prefetch", 2), ("interactive-late", 0), ("visible", 1)] {
            tasks.append(Task {
                try await gate.acquire(priority: priority)
                order.add(name)
            })
            // Each waits before the next asks.
            while await gate.waitingCount < tasks.count { await Task.yield() }
        }
        await latch.release()
        for task in tasks { try await task.value }
        #expect(order.all == ["interactive-late", "visible", "prefetch", "revalidate"])
        // One a second: four waits.
        #expect(clock.now.timeIntervalSince(Sample.now) >= 4)
    }

    @Test func aCancelledWaiterLeavesWithoutAStart() async throws {
        let clock = TestClock()
        let latch = Latch()
        let gate = StartGate(capacity: 1, interval: 0, now: { clock.now }, sleep: { _ in await latch.wait() })
        try await gate.acquire(priority: 0)
        let waiting = Task { try await gate.acquire(priority: 0) }
        while await gate.waitingCount < 1 { await Task.yield() }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        #expect(await gate.waitingCount == 0)
        await gate.release()
        #expect(await gate.granted == 1)
    }

    @Test func afterATooManyRequestsAHostGetsOneAtATimeAndOneASecond() async throws {
        let clock = TestClock()
        let sleeps = SleepLog()
        let gate = StartGate(capacity: 6, interval: 0, throttledInterval: 1, now: { clock.now }, sleep: { sleeps.add($0); clock.advance($0) })
        await gate.throttle(for: 60, retryAfter: 5)
        #expect(await gate.isThrottled)
        // Nothing before Retry-After, then one a second.
        for _ in 0..<3 {
            try await gate.acquire(priority: 1)
            await gate.release()
        }
        #expect(sleeps.all.count == 3 && abs(sleeps.all[0] - 5) < 0.01 && sleeps.all[1...].allSatisfy { abs($0 - 1) < 0.01 })
        clock.advance(61)
        #expect(await !gate.isThrottled)
    }

    @Test func thirtyPicturesThroughTheRealTransportNeverWaitASecond() async throws {
        let harness = NetworkHarness { request, _ in
            request.url.path.hasPrefix("/page") ? StubServer.Reply(status: 200, body: Data("page".utf8)) : StubServer.Reply(status: 200, body: DiskStage.png(400).data)
        }
        let transport = WorkshopNetworkTransport(configuration: harness.configuration())
        let host = harness.server.host
        try await withThrowingTaskGroup(of: Void.self) { group in
            for number in 0..<30 {
                group.addTask {
                    _ = try await transport.send(WorkshopRequest(kind: .picture, url: URL(string: "https://\(host)/ugc/\(number)/A/")!, priority: .visible))
                }
            }
            try await group.waitForAll()
        }
        #expect(harness.sleeps.all.isEmpty)
        #expect(await transport.pictureGates.gate(for: host).peakInFlight <= 6)
        #expect(await transport.startedRequests == 30)
        // Pages keep their second: two of them, one wait.
        _ = try await transport.send(harness.page("/page1"))
        _ = try await transport.send(harness.page("/page2"))
        #expect(harness.sleeps.all == [1])
    }

    @Test func aPictureHostThatAnswersTooManyRequestsIsThrottled() async throws {
        let harness = NetworkHarness { _, number in
            number == 1 ? StubServer.Reply(status: 429, headers: ["Retry-After": "3"]) : StubServer.Reply(status: 200, body: DiskStage.png(100).data)
        }
        let transport = WorkshopNetworkTransport(configuration: harness.configuration())
        let host = harness.server.host
        _ = try await transport.send(WorkshopRequest(kind: .picture, url: URL(string: "https://\(host)/ugc/1/A/")!))
        #expect(await transport.pictureGates.gate(for: host).isThrottled)
        // The backoff waited the server's 3 s; the next start comes at least a second after it.
        _ = try await transport.send(WorkshopRequest(kind: .picture, url: URL(string: "https://\(host)/ugc/2/A/")!))
        #expect(harness.sleeps.all.first == 3 && harness.server.requests.count == 3)
    }

    @Test func aRequestCancelledBeforeItsTurnSendsNothing() async throws {
        let latch = Latch()
        let harness = NetworkHarness { _, _ in StubServer.Reply(status: 200, body: Data("ok".utf8)) }
        var configuration = harness.configuration()
        let clock = harness.clock
        configuration.sleep = { seconds in
            await latch.wait()
            clock.advance(seconds)
        }
        let transport = WorkshopNetworkTransport(configuration: configuration)
        _ = try await transport.send(harness.page("/first"))
        let second = Task { try await transport.send(harness.page("/second")) }
        while await transport.pageGate.waitingCount < 1 { await Task.yield() }
        second.cancel()
        await #expect(throws: CancellationError.self) { _ = try await second.value }
        await latch.release()
        #expect(harness.server.requests.map(\.url.path) == ["/first"])
        #expect(await transport.startedRequests == 1)
    }
}

final class ActiveCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var now = 0
    private var most = 0
    func enter() { lock.withLock { now += 1; most = max(most, now) } }
    func leave() { lock.withLock { now -= 1 } }
    var peak: Int { lock.withLock { most } }
}

// MARK: The first frame over the network

/// A picture host that answers `Range` requests (206) from `body`, or ignores them (200).
func rangeServer(_ body: Data, honoursRange: Bool = true, contentRange: (@Sendable (Int, Int, Int) -> String)? = nil) -> NetworkHarness {
    NetworkHarness { request, _ in
        guard honoursRange, let header = request.headers["Range"], header.hasPrefix("bytes=") else {
            return StubServer.Reply(status: 200, headers: ["Content-Type": "image/gif"], body: body)
        }
        let bounds = header.dropFirst(6).split(separator: "-").compactMap { Int($0) }
        let first = bounds[0]
        let last = min(bounds[1], body.count - 1)
        let range = contentRange?(first, last, body.count) ?? "bytes \(first)-\(last)/\(body.count)"
        return StubServer.Reply(status: 206, headers: ["Content-Range": range], body: Data(body[first...last]))
    }
}

func firstFrameRequest(_ harness: NetworkHarness, _ path: String = "/ugc/1/A/") -> WorkshopRequest {
    WorkshopRequest(kind: .picture, url: URL(string: "https://\(harness.server.host)\(path)")!, priority: .visible, firstFrame: true)
}

func smallChunks(_ harness: NetworkHarness, ceiling: Int = 2 * 1024 * 1024) -> WorkshopNetworkTransport {
    var configuration = harness.configuration()
    configuration.firstFrameChunkBytes = 1024
    configuration.firstFrameMaximumBytes = ceiling
    return WorkshopNetworkTransport(configuration: configuration)
}

@Suite struct WorkshopFirstFrameTransportTests {
    @Test func aGIFIsReadInGrowingRangesUntilItsFirstFrameEnds() async throws {
        let gif = GIFBytes.make(frames: 3, padBefore: 2_000, padBetween: 5_000)
        #expect(gif.frameZeroEnd > 2_048 && gif.frameZeroEnd < 3_072)
        let harness = rangeServer(gif.data)
        let data = try await smallChunks(harness).send(firstFrameRequest(harness))
        #expect(data == GIFFirstFrame.cut(gif.data))
        #expect(harness.server.requests.map { $0.headers["Range"] ?? "" } == ["bytes=0-1023", "bytes=1024-3071"])
    }

    @Test func aHostThatIgnoresRangeIsReadToTheEndOfTheFirstFrame() async throws {
        let gif = GIFBytes.make(frames: 2, padBefore: 500, padBetween: 50_000)
        let harness = rangeServer(gif.data, honoursRange: false)
        let data = try await smallChunks(harness).send(firstFrameRequest(harness))
        #expect(data == GIFFirstFrame.cut(gif.data) && harness.server.requests.count == 1)
    }

    @Test func aJPEGComesWholeInTwoRequests() async throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + [UInt8](repeating: 7, count: 2_996))
        let harness = rangeServer(jpeg)
        let data = try await smallChunks(harness).send(firstFrameRequest(harness))
        #expect(data == jpeg)
        #expect(harness.server.requests.map { $0.headers["Range"] ?? "" } == ["bytes=0-1023", "bytes=1024-2999"])
        // A small picture fits the first range.
        let small = Data([0x89, 0x50, 0x4E, 0x47] + [UInt8](repeating: 1, count: 300))
        let tiny = rangeServer(small)
        #expect(try await smallChunks(tiny).send(firstFrameRequest(tiny)) == small && tiny.server.requests.count == 1)
    }

    @Test func aFirstFrameBeyondTheCeilingAndABadContentRangeFail() async throws {
        let large = GIFBytes.make(frames: 2, padBefore: 5_000)
        let harness = rangeServer(large.data)
        guard case .unavailable(let detail)? = await catalogError({ _ = try await smallChunks(harness, ceiling: 2_048).send(firstFrameRequest(harness)) }) else {
            Issue.record("a first frame beyond the ceiling should fail")
            return
        }
        #expect(detail.contains("does not end within 2048 bytes") && harness.server.requests.count == 2)
        let lying = rangeServer(large.data) { first, last, total in "bytes \(first + 1)-\(last)/\(total)" }
        guard case .unavailable? = await catalogError({ _ = try await smallChunks(lying).send(firstFrameRequest(lying)) }) else {
            Issue.record("a Content-Range that does not fit should fail")
            return
        }
    }

    @Test func contentRangeIsReadStrictly() {
        typealias Parts = WorkshopNetworkTransport.ContentRange
        #expect(Parts("bytes 0-65535/269428") == Parts("bytes 0-65535/269428") && Parts("bytes 0-65535/269428")?.total == 269_428)
        #expect(Parts("bytes 0-65535/*")?.total == nil && Parts("bytes 0-65535/*")?.length == 65_536)
        for bad in [nil, "", "bytes", "bytes 5-4/10", "bytes 0-10/10", "items 0-1/2", "bytes -1-3/9"] { #expect(Parts(bad) == nil, "\(bad ?? "nil")") }
    }
}

// MARK: The catalogue with a disk cache

final class CountingTransport: WorkshopTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [WorkshopRequest] = []
    private var cancelled = 0
    let delay: Duration
    let answer: @Sendable (WorkshopRequest) throws -> Data

    init(delay: Duration = .zero, answer: @escaping @Sendable (WorkshopRequest) throws -> Data) {
        self.delay = delay
        self.answer = answer
    }

    var requests: [WorkshopRequest] { lock.withLock { sent } }
    var cancellations: Int { lock.withLock { cancelled } }

    func send(_ request: WorkshopRequest) async throws -> Data {
        lock.withLock { sent.append(request) }
        if delay > .zero {
            do {
                try await Task.sleep(for: delay)
            } catch {
                lock.withLock { cancelled += 1 }
                throw error
            }
        }
        return try answer(request)
    }
}

struct SpeedWorld {
    let disk = DiskStage()
    let query = WorkshopFilter.defaults.query(ageGateConfirmed: false)
    let gif = GIFBytes.make(frames: 4, padBefore: 300, padBetween: 3_000)

    static func tiles(_ count: Int = 30, first: Int = 1) -> [WorkshopBrowseItem] {
        (first..<(first + count)).map { number in
            var item = Sample.tile("39000\(String(format: "%05d", number))", "Invented \(number)")
            item.previewURL = "https://images.steamusercontent.com/ugc/77000000000000\(String(format: "%04d", number))/C0FFEE\(String(format: "%04d", number))/"
            return item
        }
    }

    func pages() -> [String: String] {
        var pages: [String: String] = [:]
        pages[query.address()] = WorkshopSamplePages.browsePage(query: query, items: SpeedWorld.tiles(), totalCount: 90)
        var second = query
        second.page = 2
        pages[second.address()] = WorkshopSamplePages.browsePage(query: second, items: SpeedWorld.tiles(first: 31), totalCount: 90)
        pages[WorkshopCatalog.itemAddress(id: "3900000101")] = WorkshopSamplePages.itemPage(Sample.itemPage(), now: Sample.now)
        pages[WorkshopCatalog.authorAddress(steamID: Sample.creator, page: 1)] = WorkshopSamplePages.authorPage(Sample.authorPage())
        return pages
    }

    func transport(delay: Duration = .zero) -> CountingTransport {
        let pages = self.pages()
        let gif = self.gif.data
        return CountingTransport(delay: delay) { request in
            if request.kind == .picture { return gif }
            guard let page = pages[request.url.absoluteString] else { throw WorkshopCatalogError.unavailable("no page for \(request.url.absoluteString)") }
            return Data(page.utf8)
        }
    }

    /// A catalogue as the window makes it at a launch: memory empty, the disk cache as left.
    func launch(_ transport: any WorkshopTransport) -> WorkshopCatalog {
        var configuration = WorkshopCatalog.Configuration()
        let clock = disk.clock
        configuration.now = { clock.now }
        configuration.diskCache = disk.cache()
        return WorkshopCatalog(transport: transport, configuration: configuration)
    }
}

@Suite struct WorkshopCatalogSpeedTests {
    @Test func aPageSeenOnceShowsAtOnceAfterARelaunchAndIsAskedAgainWhenStale() async throws {
        let world = SpeedWorld()
        defer { world.disk.scratch.remove() }
        let transport = world.transport()
        let first = try await world.launch(transport).browse(world.query)
        #expect(transport.requests.count == 1 && first.staleness == nil && first.items.count == 30)

        // Relaunched within ten minutes: shown from disk and not asked again.
        world.disk.clock.advance(300)
        let second = world.launch(transport)
        let shown = try #require(await second.cachedBrowse(world.query))
        #expect(shown.items == first.items && shown.fromCache && shown.staleness == .fresh(age: 300))
        let fresh = try await second.browse(world.query, policy: .normal, priority: .interactive)
        #expect(fresh.staleness == .fresh(age: 300) && transport.requests.count == 1)

        // Older than ten minutes: still shown at once, as stale, and asked again with one request.
        world.disk.clock.advance(600)
        let third = world.launch(transport)
        #expect(await third.cachedBrowse(world.query)?.staleness == .stale(age: 900))
        let again = try await third.browse(world.query, policy: .normal, priority: .revalidate)
        #expect(again.staleness == nil && transport.requests.count == 2 && transport.requests[1].priority == .revalidate)

        // Older than a day: not shown.
        world.disk.clock.advance(86_401)
        let fourth = world.launch(transport)
        #expect(await fourth.cachedBrowse(world.query) == nil)
        guard case .unavailable? = await catalogError({ _ = try await fourth.browse(world.query, policy: .cacheOnly) }) else {
            Issue.record("cacheOnly without a page should be unavailable")
            return
        }
        #expect(transport.requests.count == 2)
        // «Перезагрузка» asks even when the page is fresh.
        _ = try await fourth.browse(world.query, policy: .refresh)
        _ = try await fourth.browse(world.query, refresh: true)
        #expect(transport.requests.count == 4)
    }

    @Test func thumbnailsAreAskedOnceEverAndKeptCutBehindTheirFirstFrame() async throws {
        let world = SpeedWorld()
        defer { world.disk.scratch.remove() }
        let transport = world.transport()
        let catalog = world.launch(transport)
        let page = try await catalog.browse(world.query)
        let addresses = page.items.compactMap(\.thumbnailURL)
        #expect(addresses.count == 30)
        let outcome = await catalog.pictures(addresses, priority: .visible)
        #expect(outcome.fetched == 30 && outcome.held == 0 && outcome.failed == 0)
        let pictureRequests = transport.requests.filter { $0.kind == .picture }
        #expect(pictureRequests.count == 30 && pictureRequests.allSatisfy { $0.firstFrame && $0.priority == .visible })
        let picture = try await catalog.picture(address: addresses[0])
        #expect(picture.fileExtension == "gif" && picture.data == GIFFirstFrame.cut(world.gif.data) && picture.data.count < world.gif.data.count)
        #expect(transport.requests.filter { $0.kind == .picture }.count == 30)

        // A relaunch a week later: every thumbnail from disk, no request.
        world.disk.clock.advance(7 * 86_400)
        let later = world.launch(transport)
        let again = await later.pictures(addresses, priority: .visible)
        #expect(again.held == 30 && again.fetched == 0 && transport.requests.filter { $0.kind == .picture }.count == 30)
        #expect(await later.cachedPicture(address: addresses[3]) == picture)
        // A picture the window could not decode is forgotten and asked again.
        await later.forgetPicture(address: addresses[3])
        #expect(await later.cachedPicture(address: addresses[3]) == nil)
        _ = try await later.picture(address: addresses[3], purpose: .tile, priority: .interactive)
        #expect(transport.requests.filter { $0.kind == .picture }.count == 31 && transport.requests.last?.priority == .interactive)
        // The large picture of the details is kept apart from the tiles.
        let preview = try #require(page.items[0].previewURL)
        _ = try await later.picture(address: preview, purpose: .preview, priority: .interactive)
        #expect(world.disk.cache().usage()["previews"]?.files == 1)
    }

    @Test func detailsAndAuthorPagesKeepTheirOwnLifetimes() async throws {
        let world = SpeedWorld()
        defer { world.disk.scratch.remove() }
        let transport = world.transport()
        let details = try await world.launch(transport).details(id: "3900000101")
        _ = try await world.launch(transport).author(steamID: Sample.creator)
        #expect(transport.requests.count == 2 && details.title == "Quiet Harbour")

        world.disk.clock.advance(2 * 3_600)
        let later = world.launch(transport)
        let shown = try #require(await later.cachedDetails(id: "3900000101"))
        #expect(shown.title == "Quiet Harbour" && shown.staleness == .stale(age: 7_200))
        #expect(await later.cachedAuthor(steamID: Sample.creator)?.staleness == .stale(age: 7_200))
        // At «prefetch» (the pointer rests on a tile) the stale details are asked again.
        _ = try await later.details(id: "3900000101", policy: .normal, priority: .prefetch)
        #expect(transport.requests.count == 3 && transport.requests[2].priority == .prefetch)

        world.disk.clock.advance(25 * 3_600)
        let dayLater = world.launch(transport)
        #expect(await dayLater.cachedAuthor(steamID: Sample.creator) == nil)
        #expect(await dayLater.cachedDetails(id: "3900000101")?.staleness?.isStale == true)
        world.disk.clock.advance(7 * 86_400)
        #expect(await world.launch(transport).cachedDetails(id: "3900000101") == nil)
    }

    @Test func identicalRequestsInFlightAreOneAndAllCancelledCallersCancelIt() async throws {
        let world = SpeedWorld()
        defer { world.disk.scratch.remove() }
        let transport = world.transport(delay: .milliseconds(300))
        let catalog = world.launch(transport)
        let query = world.query
        async let one = catalog.browse(query)
        async let two = catalog.browse(query)
        let (a, b) = try await (one, two)
        #expect(a.items == b.items && transport.requests.count == 1)
        let addresses = a.items.compactMap(\.thumbnailURL)
        async let p = catalog.picture(address: addresses[0])
        async let q = catalog.picture(address: addresses[0])
        _ = try await (p, q)
        #expect(transport.requests.filter { $0.kind == .picture }.count == 1)

        // The only caller is cancelled: the request is cancelled too.
        var next = query
        next.page = 2
        let lone = Task { try await catalog.browse(next) }
        try await Task.sleep(for: .milliseconds(80))
        lone.cancel()
        await #expect(throws: CancellationError.self) { _ = try await lone.value }
        try await Task.sleep(for: .milliseconds(50))
        #expect(transport.cancellations == 1)
        #expect(await catalog.requestsInFlight == 0)
    }

    @Test func prefetchAsksTheNextPageAndItsPicturesOnceAtPrefetchPriority() async throws {
        let world = SpeedWorld()
        defer { world.disk.scratch.remove() }
        let transport = world.transport()
        let catalog = world.launch(transport)
        var next = world.query
        next.page = 2
        let first = try await catalog.prefetch(next)
        #expect(first.page.currentPage == 2 && first.picturesFetched == 30 && first.picturesHeld == 0)
        #expect(transport.requests.count == 31 && transport.requests.allSatisfy { $0.priority == .prefetch })
        let second = try await catalog.prefetch(next)
        #expect(second.picturesHeld == 30 && second.picturesFetched == 0 && transport.requests.count == 31)
        // When he opens that page it is there at once.
        #expect(try await catalog.browse(next).fromCache && transport.requests.count == 31)
    }

    @Test func withoutADiskCacheNothingIsWrittenAndMemoryKeepsTenMinutes() async throws {
        let world = SpeedWorld()
        defer { world.disk.scratch.remove() }
        let transport = world.transport()
        var configuration = WorkshopCatalog.Configuration()
        let clock = world.disk.clock
        configuration.now = { clock.now }
        let catalog = WorkshopCatalog(transport: transport, configuration: configuration)
        _ = try await catalog.browse(world.query)
        clock.advance(599)
        #expect(await catalog.cachedBrowse(world.query)?.staleness == .fresh(age: 599))
        clock.advance(2)
        #expect(await catalog.cachedBrowse(world.query) == nil)
        #expect(!exists(world.disk.folder))
    }
}

@Suite struct WorkshopSpeedCommandTests {
    @Test func speedTimesOnePageAndTheFirstFramesOfItsEveryoneThumbnails() async throws {
        let world = SpeedWorld()
        defer { world.disk.scratch.remove() }
        var approved = world.query
        approved.requiredTags.append("Approved")
        approved = approved.normalized
        let address = approved.address()
        let page = WorkshopSamplePages.browsePage(query: approved, items: SpeedWorld.tiles(), totalCount: 30)
        let gif = world.gif.data
        let transport = WorkshopMemoryTransport { request in
            if request.kind == .picture { return gif }
            guard request.url.absoluteString == address else { throw WorkshopCatalogError.unavailable("not this page") }
            return Data(page.utf8)
        }
        let harness = WorkshopCommandTests.harness(transport)
        defer { harness.scratch.remove() }
        let cache = world.disk.scratch.url.appendingPathComponent("speed-cache")
        let result = await harness.run("workshop", "speed", "--pictures", "4", "--cache", cache.path, "--json")
        #expect(result.exitCode == LibraryCLI.exitSuccess)
        let report = try JSONDecoder().decode(WorkshopSpeedReport.self, from: Data(result.output.utf8))
        #expect(report.tiles == 30 && report.pictures.count == 4 && report.address == approved.address() && report.requestsStarted == nil)
        #expect(report.pictures.allSatisfy { $0.bytes == GIFFirstFrame.cut(gif)?.count && $0.fileExtension == "gif" && !$0.fromCache && $0.error == nil })
        #expect(transport.requests.count == 5 && transport.requests.filter { $0.kind == .picture }.allSatisfy(\.firstFrame))
        // A second run is served by the disk cache it named.
        let warm = try JSONDecoder().decode(WorkshopSpeedReport.self, from: Data(await harness.run("workshop", "speed", "--pictures", "4", "--cache", cache.path, "--json").output.utf8))
        #expect(warm.pageFromCache && warm.pictures.allSatisfy(\.fromCache) && transport.requests.count == 5)
        #expect(await harness.run("workshop", "speed", "--pictures", "30").exitCode == LibraryCLI.exitUsage)
    }
}
