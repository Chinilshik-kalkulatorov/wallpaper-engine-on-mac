import AgentCore
import AppKit

/// Capability `steam-row` (docs/02-architecture.md, amendment of 2026-12-02): keeps the launch
/// entry of the purchased Steam row in place by running the row helper at the start of the agent
/// and after the last `steam_osx` process has ended, at most once a minute. The decisions are
/// `SteamRowSchedule` and `SteamRowHelper.plan` (AgentCore); this class holds the timers and the
/// child. The agent reads and writes no file of Steam itself.
@MainActor
final class SteamRowWatcher {
    private let plan: SteamRowHelper.Plan
    private let log: FileLog
    private var schedule: SteamRowSchedule
    private var status = SteamRowStatus()
    private var pollTimer: Timer?
    private var runTimer: Timer?
    /// The injected process list of a test agent: how many clients count as running.
    private var testProcesses: Int
    private var stopped = false

    init(plan: SteamRowHelper.Plan, log: FileLog) {
        self.plan = plan
        self.log = log
        self.schedule = SteamRowSchedule(minimumInterval: plan.minimumInterval)
        self.testProcesses = plan.initialProcesses
        if plan.executable == nil {
            status.lastResult = SteamRowResult.disabled
            status.lastDetail = plan.reason
        }
    }

    /// `state.steamRow`.
    func currentStatus() -> SteamRowStatus { status }

    func start() {
        if let executable = plan.executable {
            log.write("steam row: the helper is \(executable.path) \(plan.arguments.joined(separator: " "))"
                + (plan.injectedProcesses ? "; TEST HOOK: the list of Steam client processes is the test's (\(testProcesses) at start), never the system's" : ""))
        } else {
            log.write("steam row: no helper is run (\(plan.reason ?? "disabled"))")
        }
        // An agent that runs no helper looks for no client either, unless a test drives the list.
        guard plan.executable != nil || plan.injectedProcesses else { return }
        look()
        let timer = Timer.scheduledTimer(withTimeInterval: plan.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        timer.tolerance = plan.pollInterval / 5
        pollTimer = timer
    }

    func stop() {
        stopped = true
        pollTimer?.invalidate()
        pollTimer = nil
        runTimer?.invalidate()
        runTimer = nil
        SteamRowRunner.terminateAll()
    }

    /// Test hook `steam-processes`. False for an agent whose list is the system's.
    func setTestProcessCount(_ count: Int) -> Bool {
        guard plan.injectedProcesses else { return false }
        testProcesses = count
        look()
        return true
    }

    /// One look at the process list, and a run when one is due.
    private func look() {
        guard !stopped else { return }
        let running = (plan.injectedProcesses ? testProcesses : ProcessList.count(named: ProcessList.steamClient)) > 0
        if running != status.steamRunning {
            log.write("steam row: a Steam client process \(running ? "runs" : "no longer runs")")
        }
        status.steamRunning = running
        schedule.observe(steamRunning: running)
        consider()
    }

    /// Starts the run that is due, now or when the minute since the last one is over.
    private func consider() {
        guard !stopped, plan.executable != nil, runTimer == nil else { return }
        guard let delay = schedule.delay(at: ProcessInfo.processInfo.systemUptime) else { return }
        if delay <= 0 {
            run()
            return
        }
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.runTimer = nil
                self?.consider()
            }
        }
        timer.tolerance = min(1, delay / 10)
        runTimer = timer
    }

    private func run() {
        guard let executable = plan.executable else { return }
        schedule.began(at: ProcessInfo.processInfo.systemUptime)
        status.runs += 1
        status.running = true
        status.lastRunAt = Date().timeIntervalSince1970
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            // A missing helper is state, never a loop: nothing asks again before the next start
            // of the agent or the next end of a Steam client.
            status.running = false
            status.lastExit = nil
            status.lastResult = SteamRowResult.helperMissing
            status.lastDetail = "no row helper at \(executable.path)"
            schedule.ended()
            log.write("steam row: \(status.lastDetail ?? "")")
            return
        }
        let arguments = plan.arguments
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let outcome = SteamRowRunner.run(executable: executable, arguments: arguments, timeout: SteamRowHelper.timeout)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finished(outcome) }
            }
        }
    }

    private func finished(_ outcome: SteamRowRunner.Outcome) {
        status.record(outcome)
        schedule.ended()
        log.write("steam row: the helper said \(status.lastResult)"
            + " (installed \(status.installed), patched \(status.patched)"
            + (status.lastExit.map { ", exit status \($0)" } ?? "") + ")"
            + (status.lastDetail.map { ": \($0)" } ?? ""))
        // A client that ended while the helper ran made another run due.
        consider()
    }
}
