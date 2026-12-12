import Darwin
import Foundation

/// Runs the subscribe helper for the window (1.1.0): «Подписаться» and «Отписаться» in one click,
/// and the client's state of an item.
///
/// The window starts `driftglass-steamugc` as a child process on his click, with an overall limit
/// (30 s for one id), and reads its JSON lines. When the answer says the one-click way cannot be
/// used (`SteamUGCResult.fallsBackToSteamPage`: Steam not running, the library missing, untrusted
/// or without the interface, an init failure, a build that is not installed), «Подписаться» opens
/// the item's page in Steam as in 1.0.0 and the tile says why (`russianText`).
///
/// The process runner is behind `SteamUGCHelperRunning`, so that the window's tests use a fake and
/// never start the helper.
public protocol SteamUGCHelperRunning: Sendable {
    /// Runs the helper with `arguments`, hands every line of its standard output to `line` as it
    /// comes, and returns its exit status. Ends the helper after `limit` seconds (`timedOut`
    /// true). Cancelling the caller's task closes the helper's standard input (it ends a
    /// `--follow` and shuts its Steam session down), then ends it.
    func run(arguments: [String], limit: Double, line: @escaping @Sendable (String) -> Void) async -> SteamUGCHelperExit
}

public struct SteamUGCHelperExit: Sendable, Equatable {
    public var status: Int32
    public var timedOut: Bool
    /// The helper could not be started at all (why).
    public var launchProblem: String?

    public init(status: Int32, timedOut: Bool = false, launchProblem: String? = nil) {
        self.status = status
        self.timedOut = timedOut
        self.launchProblem = launchProblem
    }
}

/// The helper as a child process (`Process`), standard input a pipe that stays open until the run
/// ends or is cancelled, standard error discarded.
public struct SteamUGCProcessRunner: SteamUGCHelperRunning {
    public var executable: URL
    /// The environment of the helper; nil: the window's own.
    public var environment: [String: String]?

    public init(executable: URL, environment: [String: String]? = nil) {
        self.executable = executable
        self.environment = environment
    }

    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var pending = Data()
        var timedOut = false
        var status: Int32?
        var endOfOutput = false
        var continuation: CheckedContinuation<SteamUGCHelperExit, Never>?
        var finished: SteamUGCHelperExit?
    }

    public func run(arguments: [String], limit: Double, line: @escaping @Sendable (String) -> Void) async -> SteamUGCHelperExit {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let box = Box()
        // The run is over when the helper has ended and its output has been read to the end.
        let settle: @Sendable () -> Void = {
            let (exit, continuation): (SteamUGCHelperExit?, CheckedContinuation<SteamUGCHelperExit, Never>?) = box.lock.withLock {
                guard box.finished == nil, box.endOfOutput, let status = box.status else { return (nil, nil) }
                let exit = SteamUGCHelperExit(status: status, timedOut: box.timedOut)
                box.finished = exit
                let waiting = box.continuation
                box.continuation = nil
                return (exit, waiting)
            }
            if let exit { continuation?.resume(returning: exit) }
        }
        process.terminationHandler = { ended in
            box.lock.withLock { box.status = ended.terminationStatus }
            settle()
        }
        do {
            try process.run()
        } catch {
            return SteamUGCHelperExit(status: 127, launchProblem: "\(executable.path) could not be started: \(error.localizedDescription)")
        }
        let reader = output.fileHandleForReading
        DispatchQueue.global().async {
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                let lines: [String] = box.lock.withLock {
                    box.pending.append(chunk)
                    var found: [String] = []
                    while let end = box.pending.firstIndex(of: 0x0A) {
                        found.append(String(decoding: box.pending[box.pending.startIndex..<end], as: UTF8.self))
                        box.pending.removeSubrange(box.pending.startIndex...end)
                    }
                    return found
                }
                for text in lines where !text.isEmpty { line(text) }
            }
            let last: String = box.lock.withLock {
                defer { box.pending = Data() }
                return String(decoding: box.pending, as: UTF8.self)
            }
            if !last.isEmpty { line(last) }
            box.lock.withLock { box.endOfOutput = true }
            settle()
        }
        let pid = process.processIdentifier
        let writer = input.fileHandleForWriting
        // Ends the helper: its input closes first (a following helper shuts its session down by
        // itself), TERM after 2 s, KILL after 5 s.
        let end: @Sendable (Bool) -> Void = { timedOut in
            if timedOut { box.lock.withLock { box.timedOut = true } }
            try? writer.close()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if box.lock.withLock({ box.status == nil }) { kill(pid, SIGTERM) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if box.lock.withLock({ box.status == nil }) { kill(pid, SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + max(0.1, limit)) {
            if box.lock.withLock({ box.status == nil }) { end(true) }
        }
        let exit = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<SteamUGCHelperExit, Never>) in
                let done: SteamUGCHelperExit? = box.lock.withLock {
                    if let finished = box.finished { return finished }
                    box.continuation = continuation
                    return nil
                }
                if let done { continuation.resume(returning: done) }
            }
        } onCancel: {
            end(false)
        }
        try? writer.close()
        return exit
    }
}

public final class SteamUGCClient: Sendable {
    /// The overall limit of a run for one id; every further id adds `perExtraIDSeconds`.
    public static let limitSeconds: Double = 30
    public static let perExtraIDSeconds: Double = 20
    /// The longest `follow` (Steam shows Wallpaper Engine as running while it lasts).
    public static let followLimitSeconds: Double = 30 * 60

    private let runner: any SteamUGCHelperRunning

    public init(runner: any SteamUGCHelperRunning) {
        self.runner = runner
    }

    /// The helper inside an application bundle: `<bundle>/Contents/Helpers/driftglass-steamugc`.
    public static func helperURL(bundle: URL) -> URL {
        bundle.appendingPathComponent("Contents/Helpers/\(SteamUGC.helperName)")
    }

    /// The client of the helper that lies in `bundle`.
    public static func inBundle(_ bundle: URL, environment: [String: String]? = nil) -> SteamUGCClient {
        SteamUGCClient(runner: SteamUGCProcessRunner(executable: helperURL(bundle: bundle), environment: environment))
    }

    /// Subscribes to every id in one Steam session; one result per id, in order. A preset's base
    /// is not subscribed by Steam on its own: the window passes both ids.
    public func subscribe(_ ids: [String]) async -> [SteamUGCResult] { await perItem("subscribe", ids) }

    public func unsubscribe(_ ids: [String]) async -> [SteamUGCResult] { await perItem("unsubscribe", ids) }

    /// The client's state of every id (subscribed, installed, downloading with bytes, …).
    public func state(_ ids: [String]) async -> [SteamUGCResult] { await perItem("state", ids) }

    /// How many items the account subscribes to.
    public func count() async -> SteamUGCResult {
        let run = await collect(["count", "--json"], limit: SteamUGCClient.limitSeconds, progress: nil)
        return run.lines.last ?? run.failure
    }

    /// Follows one item until the client has it installed (state and bytes every half second to
    /// `progress`), at most `limit` seconds or until the caller's task is cancelled.
    /// `subscribeFirst` subscribes it in the same Steam session.
    ///
    /// Returns `ok` only for a line that shows the file settled (`SteamUGCItemState.isSettled`).
    /// A subscribe that is not `ok` is returned as it is (the helper does not follow then). A run
    /// that ends before the file is settled returns its last line as `timeout` (the helper's or
    /// the window's limit) or `failed` (it ended otherwise, a cancelled caller included), with the
    /// state and bytes it saw.
    public func follow(_ id: String, subscribeFirst: Bool = false, limit: Double = SteamUGCClient.followLimitSeconds,
                       progress: @escaping @Sendable (SteamUGCResult) -> Void) async -> SteamUGCResult {
        guard let number = SteamUGCClient.validID(id) else { return SteamUGCClient.invalid(id) }
        let run = await collect([subscribeFirst ? "subscribe" : "state", String(number), "--follow", String(number), "--json"],
                                limit: limit + SteamUGCClient.limitSeconds, progress: progress)
        // A refusal before the session (no id), or the command's own line when it was not ok.
        if let first = run.lines.first, first.result != .ok { return first }
        guard var last = run.lines.last else { return run.failure }
        if last.result != .ok { return last }
        if last.state?.isSettled == true { return last }
        if run.exit.timedOut {
            last.result = .timeout
            last.detail = "the client had not finished the file within \(Int(limit)) s"
        } else {
            last.result = .failed
            last.detail = Task.isCancelled ? "the follow was stopped before the client had the file"
                : "the helper ended with status \(run.exit.status) before the client had the file"
        }
        return last
    }

    static func validID(_ text: String) -> UInt64? {
        WorkshopID.normalize(text).flatMap(SteamUGC.parseID)
    }

    static func invalid(_ id: String) -> SteamUGCResult {
        SteamUGCResult(result: .failed, id: id, detail: "\(id) is not a Workshop id")
    }

    private func perItem(_ action: String, _ ids: [String]) async -> [SteamUGCResult] {
        var numbers: [UInt64] = []
        for id in ids {
            guard let number = SteamUGCClient.validID(id) else { return ids.map { SteamUGCClient.validID($0) == nil ? SteamUGCClient.invalid($0) : SteamUGCResult(result: .failed, id: $0, detail: "not asked: another id of the request is not a Workshop id") } }
            if !numbers.contains(number) { numbers.append(number) }
        }
        guard !numbers.isEmpty else { return [] }
        let limit = SteamUGCClient.limitSeconds + Double(numbers.count - 1) * SteamUGCClient.perExtraIDSeconds
        let run = await collect([action] + numbers.map(String.init) + ["--json"], limit: limit, progress: nil)
        // An answer that is not about an item (the helper refused before the session) holds for all.
        if let first = run.lines.first, first.id == nil {
            return numbers.map { number in
                var copy = first
                copy.id = String(number)
                return copy
            }
        }
        return numbers.map { number in
            run.lines.last { $0.id == String(number) } ?? {
                var failure = run.failure
                failure.id = String(number)
                return failure
            }()
        }
    }

    private final class Lines: @unchecked Sendable {
        let lock = NSLock()
        var all: [SteamUGCResult] = []
        var unreadable = 0
    }

    private func collect(_ arguments: [String], limit: Double, progress: (@Sendable (SteamUGCResult) -> Void)?) async -> (lines: [SteamUGCResult], failure: SteamUGCResult, exit: SteamUGCHelperExit) {
        let lines = Lines()
        let exit = await runner.run(arguments: arguments, limit: limit) { text in
            guard let data = text.data(using: .utf8), let result = try? JSONDecoder().decode(SteamUGCResult.self, from: data) else {
                lines.lock.withLock { lines.unreadable += 1 }
                return
            }
            lines.lock.withLock { lines.all.append(result) }
            progress?(result)
        }
        let collected = lines.lock.withLock { lines.all }
        let failure: SteamUGCResult
        if let problem = exit.launchProblem {
            failure = SteamUGCResult(result: .libraryMissing, detail: problem)
        } else if exit.timedOut {
            failure = SteamUGCResult(result: .timeout, detail: "the helper did not end within \(Int(limit)) s")
        } else {
            failure = SteamUGCResult(result: .failed, detail: "the helper ended with status \(exit.status) without an answer")
        }
        return (collected, failure, exit)
    }
}
