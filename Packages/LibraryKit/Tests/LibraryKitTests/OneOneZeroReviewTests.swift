import Darwin
import Foundation
import Testing
@testable import LibraryKit

// Regression tests for the review of 1.1.0 (LibraryKit). Every id, page and picture is invented;
// no test loads Steam's library, starts a process of the helper or uses the network.

@Suite struct OneOneZeroFollowReviewTests {
    /// A subscribe Steam refuses is not followed: one line, exit 1, the session ends at once.
    @Test func aRefusedSubscribeIsNotFollowed() throws {
        let harness = UGCHarness()
        harness.fake.resultBytes = callResultBytes(eresult: 15, id: 3_900_000_101)
        harness.fake.states[3_900_000_101] = 0
        let started = harness.clock.now
        let run = harness.run(["subscribe", "3900000101", "--follow", "3900000101", "--json"])
        #expect(run.code == 1)
        #expect(run.lines.count == 1)
        let line = try #require(run.lines.first)
        #expect(line.result == .failed && line.eresult == 15)
        #expect(harness.fake.shutdowns == 1)
        // Only the call's polling moved the clock: no half-second follow steps.
        #expect(harness.clock.now.timeIntervalSince(started) < 1)

        // A call that never completes is not followed either.
        let slow = UGCHarness()
        slow.fake.completesAfter = nil
        let timedOut = slow.run(["subscribe", "3900000101", "--follow", "3900000101", "--json"])
        #expect(timedOut.code == 6 && timedOut.lines.count == 1 && timedOut.lines[0].result == .timeout && slow.fake.shutdowns == 1)
    }

    /// A follow that reaches its limit before the file is settled ends with a `timeout` line and
    /// exit 6, never with `ok`.
    @Test func aFollowThatReachesItsLimitEndsWithTimeout() throws {
        let harness = UGCHarness()
        harness.fake.states[3_900_000_101] = 0x21
        let run = harness.run(["state", "3900000101", "--follow", "3900000101", "--json"])
        #expect(run.code == 6)
        // The state line, one line every half second for 30 minutes, then the timeout line.
        #expect(run.lines.count == 1 + 3_600 + 1)
        let last = try #require(run.lines.last)
        #expect(last.result == .timeout && last.state?.raw == 0x21 && last.id == "3900000101")
        #expect(run.lines.dropLast().allSatisfy { $0.result == .ok })
        #expect(harness.fake.shutdowns == 1)
    }

    /// The window's client returns `ok` only for a settled file.
    @Test func theClientsFollowIsOkOnlyWhenTheFileIsSettled() async throws {
        typealias Line = SteamUGCResult
        let id = "3900000101"
        func line(_ result: Line.Outcome, raw: UInt32, eresult: Int? = nil) -> String {
            Line(result: result, eresult: eresult, id: id, state: SteamUGCItemState(raw: raw)).json
        }
        // What the helper of the review wrote: refused, then a follow that ended "ok" with state 0.
        let refused = ScriptedHelper(lines: [line(.failed, raw: 0, eresult: 15)] + Array(repeating: line(.ok, raw: 0), count: 3),
                                     exit: SteamUGCHelperExit(status: 1))
        let first = await SteamUGCClient(runner: refused).follow(id, subscribeFirst: true) { _ in }
        #expect(first.result == .failed && first.eresult == 15 && !first.fallsBackToSteamPage)

        // The helper's own limit: its timeout line is returned.
        let limited = ScriptedHelper(lines: [line(.ok, raw: 0x21), line(.ok, raw: 0x11), line(.timeout, raw: 0x11)], exit: SteamUGCHelperExit(status: 6))
        #expect(await SteamUGCClient(runner: limited).follow(id) { _ in }.result == .timeout)

        // The window's limit ended the helper: timeout, with the state last seen.
        let killed = ScriptedHelper(lines: [line(.ok, raw: 0x21), line(.ok, raw: 0x11)], exit: SteamUGCHelperExit(status: 15, timedOut: true))
        let late = await SteamUGCClient(runner: killed).follow(id) { _ in }
        #expect(late.result == .timeout && late.state?.raw == 0x11)

        // It ended otherwise before the file was there (input closed, a crash): failed.
        let ended = ScriptedHelper(lines: [line(.ok, raw: 0x21)], exit: SteamUGCHelperExit(status: 0))
        let stopped = await SteamUGCClient(runner: ended).follow(id) { _ in }
        #expect(stopped.result == .failed && stopped.state?.raw == 0x21)

        // Settled: ok.
        let done = ScriptedHelper(lines: [line(.ok, raw: 0x21), line(.ok, raw: 0x5)])
        #expect(await SteamUGCClient(runner: done).follow(id, subscribeFirst: true) { _ in }.result == .ok)

        // A refusal before the session is returned as it is.
        let notRunning = ScriptedHelper(lines: [Line(result: .steamNotRunning).json], exit: SteamUGCHelperExit(status: 3))
        #expect(await SteamUGCClient(runner: notRunning).follow(id, subscribeFirst: true) { _ in }.fallsBackToSteamPage)
        // No line at all: the run's failure.
        let silent = ScriptedHelper(lines: [], exit: SteamUGCHelperExit(status: 9))
        #expect(await SteamUGCClient(runner: silent).follow(id) { _ in }.result == .failed)
    }
}

@Suite struct OneOneZeroCatalogReviewTests {
    /// A page after the last one a held page names is not asked.
    @Test func prefetchDoesNotAskBeyondTheLastPage() async throws {
        let disk = DiskStage()
        defer { disk.scratch.remove() }
        let query = WorkshopFilter.defaults.query(ageGateConfirmed: false)
        let only = WorkshopSamplePages.browsePage(query: query, items: SpeedWorld.tiles(), totalCount: 30)
        let address = query.address()
        let transport = CountingTransport { request in
            guard request.url.absoluteString == address else { throw WorkshopCatalogError.unavailable("no page") }
            return Data(only.utf8)
        }
        var configuration = WorkshopCatalog.Configuration()
        let clock = disk.clock
        configuration.now = { clock.now }
        configuration.diskCache = disk.cache()
        let catalog = WorkshopCatalog(transport: transport, configuration: configuration)
        let shown = try await catalog.browse(query)
        #expect(shown.totalPages == 1 && transport.requests.count == 1)
        var next = query
        next.page = 2
        guard case .unavailable? = await catalogError({ _ = try await catalog.prefetch(next) }) else {
            Issue.record("a page beyond the last should not be prefetched")
            return
        }
        #expect(transport.requests.count == 1)
        // Also after a relaunch, from the page on disk.
        let relaunched = WorkshopCatalog(transport: transport, configuration: configuration)
        guard case .unavailable? = await catalogError({ _ = try await relaunched.prefetch(next) }) else {
            Issue.record("a page beyond the last should not be prefetched after a relaunch")
            return
        }
        #expect(transport.requests.count == 1)
    }

    /// A page stored under a clock that was ahead: far ahead it is deleted; slightly ahead it is
    /// stale for `cachedBrowse` as for `browse(.normal)`, which asks again.
    @Test func aPageFromTheFutureIsNeverCalledFresh() async throws {
        let world = SpeedWorld()
        defer { world.disk.scratch.remove() }
        let transport = world.transport()
        world.disk.clock.advance(86_400)
        _ = try await world.launch(transport).browse(world.query)
        #expect(transport.requests.count == 1)
        // The clock is corrected back a day.
        world.disk.clock.advance(-86_400)
        let corrected = world.launch(transport)
        #expect(await corrected.cachedBrowse(world.query) == nil)
        _ = try await corrected.browse(world.query, policy: .normal)
        #expect(transport.requests.count == 2)

        // Ahead by 30 s (within the tolerance): shown, but stale, and asked again.
        world.disk.clock.advance(30)
        _ = try await world.launch(transport).browse(world.query, policy: .refresh)
        #expect(transport.requests.count == 3)
        world.disk.clock.advance(-30)
        let slightly = world.launch(transport)
        let held = try #require(await slightly.cachedBrowse(world.query))
        #expect(held.staleness == .stale(age: 0) && held.staleness?.isStale == true)
        _ = try await slightly.browse(world.query, policy: .normal)
        #expect(transport.requests.count == 4)
    }

    @Test func theDiskCacheDeletesFilesStampedInTheFuture() throws {
        let stage = DiskStage()
        defer { stage.scratch.remove() }
        let cache = stage.cache()
        stage.clock.advance(86_400)
        cache.storePicture(DiskStage.png(100), address: "a", kind: .tile)
        cache.storePicture(DiskStage.png(100), address: "b", kind: .tile)
        cache.storePage(1, key: "k", kind: .browse)
        stage.clock.advance(-86_400)
        // Read: deleted.
        #expect(cache.picture(address: "a", kind: .tile) == nil)
        #expect(cache.page(key: "k", as: Int.self) == nil)
        // Trimmed: deleted without being read.
        #expect(cache.usage()["pictures"]?.files == 1)
        cache.trim()
        #expect(cache.usage()["pictures"]?.files == 0)
        // A page stored 30 s ahead is returned (the catalogue counts it stale) and kept by trim.
        cache.storePage(2, key: "s", kind: .browse, storedAt: stage.clock.now.addingTimeInterval(30))
        #expect(cache.page(key: "s", as: Int.self)?.value == 2)
    }

    /// A write that takes a folder over its limit trims that folder at once, not at the 64th write.
    @Test func aFolderOverItsLimitIsTrimmedAtTheWriteThatTookItOver() throws {
        let stage = DiskStage()
        defer { stage.scratch.remove() }
        var limits = WorkshopDiskCache.Limits()
        limits.previewBytes = 3_000
        #expect(limits.writesBetweenTrims == 64)
        let cache = stage.cache(limits: limits)
        for (index, name) in ["a", "b", "c"].enumerated() {
            cache.storePicture(DiskStage.png(1_000, mark: UInt8(index)), address: name, kind: .preview)
            stage.clock.advance(1)
        }
        #expect(cache.usage()["previews"] == WorkshopDiskCache.Usage(files: 3, bytes: 3_000))
        // Writing the same address again replaces it and does not count twice.
        for _ in 0..<5 { cache.storePicture(DiskStage.png(1_000, mark: 2), address: "c", kind: .preview) }
        #expect(cache.usage()["previews"] == WorkshopDiskCache.Usage(files: 3, bytes: 3_000))
        stage.clock.advance(1)
        cache.storePicture(DiskStage.png(1_000, mark: 9), address: "d", kind: .preview)
        #expect(cache.usage()["previews"] == WorkshopDiskCache.Usage(files: 2, bytes: 2_000))
        #expect(cache.picture(address: "d", kind: .preview) != nil && cache.picture(address: "a", kind: .preview) == nil)
        // Sixteen previews of 1 000 bytes never leave more than the limit on disk.
        for number in 0..<16 {
            cache.storePicture(DiskStage.png(1_000, mark: UInt8(number)), address: "n\(number)", kind: .preview)
            stage.clock.advance(1)
            #expect((cache.usage()["previews"]?.bytes ?? 0) <= 3_000)
        }
        // Another folder is not touched by it.
        cache.storePicture(DiskStage.png(1_000), address: "t", kind: .tile)
        #expect(cache.usage()["pictures"]?.files == 1)
    }
}
