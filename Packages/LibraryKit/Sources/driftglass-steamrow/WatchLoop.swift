import Darwin
import Foundation
import LibraryKit

// The run loop of `driftglass-steamrow watch` (1.1.1): it asks the keeper what to do and sleeps for
// as long as the keeper says, and ends cleanly on TERM or INT. Kept out of main.swift on purpose:
// closures written there are main-actor isolated, and the signal handlers run on a queue of their own.

/// Set by TERM or INT; wakes the loop at once.
final class StopSignal: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var name: String?

    func fire(_ signalName: String) {
        lock.lock()
        if name == nil { name = signalName }
        lock.unlock()
        semaphore.signal()
    }

    var fired: String? {
        lock.lock()
        defer { lock.unlock() }
        return name
    }

    /// Sleeps at most `seconds`; returns early when a signal arrives.
    func sleep(_ seconds: TimeInterval) {
        guard fired == nil else { return }
        _ = semaphore.wait(timeout: .now() + max(0, seconds))
    }
}

func runWatch(_ arguments: [String]) -> Int32 {
    let prepared: SteamRowWatch.Prepared
    switch SteamRowWatch.prepare(arguments, environment: .process()) {
    case .failure(let refusal):
        FileHandle.standardOutput.write(Data(refusal.output.utf8))
        return refusal.exitCode
    case .success(let value):
        prepared = value
    }

    let stop = StopSignal()
    let queue = DispatchQueue(label: "local.driftglass.steamrow.signals")
    var sources: [DispatchSourceSignal] = []
    for (number, name) in [(SIGTERM, "TERM"), (SIGINT, "INT")] {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
        source.setEventHandler { stop.fire(name) }
        source.resume()
        sources.append(source)
    }
    defer { sources.forEach { $0.cancel() } }

    // One keeper per support folder.
    var instance = SteamRowWatch.tryInstanceLock(prepared.instanceLockFile)
    if instance == nil {
        prepared.log.write("watch: another keeper holds \(prepared.instanceLockFile.lastPathComponent); waiting for it to end")
        while instance == nil {
            stop.sleep(prepared.timings.poll)
            if let name = stop.fired {
                prepared.log.write("keeper ended: \(name) (it never ran)")
                return 0
            }
            instance = SteamRowWatch.tryInstanceLock(prepared.instanceLockFile)
        }
    }
    defer { if let instance { close(instance) } }

    prepared.log.write(prepared.startLine)
    var keeper = prepared.makeKeeper()
    while true {
        if let name = stop.fired {
            prepared.log.write("keeper ended: \(name)")
            return 0
        }
        switch keeper.tick() {
        case .stop:
            // The keeper logged why.
            return 0
        case .wait(let seconds):
            stop.sleep(seconds)
        }
    }
}
