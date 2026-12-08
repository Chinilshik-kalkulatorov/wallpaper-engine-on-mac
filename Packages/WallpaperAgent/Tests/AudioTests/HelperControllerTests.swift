import Foundation
import Testing
@testable import AudioCore

/// The agent's handle on the helper, with a launcher that starts nothing: the interlock, the
/// arguments, the reports, the permission request.
@Suite("Audio helper controller")
@MainActor
struct HelperControllerTests {
    let files = AudioFiles(directory: URL(fileURLWithPath: "/tmp/never-written-\(UUID().uuidString)/audio"))
    let application = URL(fileURLWithPath: "/Applications/Never.app/Contents/Helpers/Driftglass Audio.app")
    final class Clock {
        var now: TimeInterval = 100
    }

    func make(mayStart: Bool, application: URL? = nil, launcher: FakeLauncher, link: MemoryHelperLink, clock: Clock = Clock()) -> HelperController {
        HelperController(files: files, mayStart: mayStart, application: application ?? self.application, agentPid: 321,
                         launcher: launcher, link: link, now: { clock.now })
    }

    /// An agent the interlock keeps away from system sound never starts the helper, never
    /// writes the wanted flag and never asks for the permission, whatever is asked of it.
    @Test func anAgentThatMayNotTouchSystemSoundNeverStartsTheHelper() async {
        let launcher = FakeLauncher()
        let link = MemoryHelperLink()
        let controller = make(mayStart: false, launcher: launcher, link: link)
        controller.setWanted(true, excludePids: [5])
        controller.poll()
        controller.setWanted(false)
        controller.setWanted(true)
        let outcome = await controller.requestPermission()
        controller.shutdown()
        #expect(launcher.launched.isEmpty)
        #expect(link.controlWrites == 0)
        #expect(controller.state == .notRunning && controller.permission == .unknown)
        guard case .refused(let reason) = outcome else {
            Issue.record("the request was not refused")
            return
        }
        #expect(reason.contains("does not touch system sound"))
    }

    @Test func theOwnersAgentStartsTheHelperWithTheRingItsPidAndTheMode() {
        let launcher = FakeLauncher()
        let link = MemoryHelperLink()
        let controller = make(mayStart: true, launcher: launcher, link: link)
        controller.setWanted(false)
        #expect(launcher.launched.isEmpty, "not wanted: not started")
        controller.setWanted(true, excludePids: [44])
        #expect(launcher.launched.count == 1)
        #expect(launcher.launched.first?.0 == application)
        #expect(launcher.launched.first?.1 == ["--ring", files.ring.path, "--agent-pid", "321", "--capture"])
        #expect(link.control == HelperControl(wanted: true, agentPid: 321, excludePids: [44], serial: 1))
        #expect(controller.state == .starting && controller.pid == 4242)
        // Its report makes it running.
        var report = HelperReport(pid: 4242, mode: .capture, phase: .capturing, permission: .granted)
        report.sampleRate = 48_000
        link.publish(report)
        controller.poll()
        #expect(controller.state == .running && controller.capturing && controller.permission == .granted)
        controller.setWanted(true, excludePids: [44])
        #expect(launcher.launched.count == 1, "a running helper is not started again")
        controller.setWanted(false)
        #expect(link.control?.wanted == false)
        controller.shutdown()
        #expect(link.control?.quit == true && link.control?.wanted == false)
    }

    @Test func aHelperThatEndsIsStartedAgainWhileWanted() {
        let launcher = FakeLauncher()
        let link = MemoryHelperLink()
        let controller = make(mayStart: true, launcher: launcher, link: link)
        controller.setWanted(true)
        link.publish(HelperReport(pid: 4242, mode: .capture, phase: .idle, permission: .notDetermined))
        controller.poll()
        #expect(controller.state == .running)
        launcher.running.remove(4242)
        controller.poll()
        #expect(launcher.launched.count == 2 && controller.state == .starting)
    }

    /// Review of 2026-11-28: a helper that lives and reports `failed` (here the permission is
    /// denied) is a running helper with an error. It is not started again, neither at once nor
    /// after the start limit or the retry delay, and its own error stays in the state.
    @Test func aLiveHelperThatReportsAFailureIsNotStartedAgain() {
        let launcher = FakeLauncher()
        let link = MemoryHelperLink()
        let clock = Clock()
        let controller = make(mayStart: true, launcher: launcher, link: link, clock: clock)
        controller.setWanted(true)
        #expect(launcher.launched.count == 1 && controller.pid == 4242)
        var report = HelperReport(pid: 4242, mode: .capture, phase: .failed, permission: .denied)
        report.errorCode = HelperError.permissionDenied.rawValue
        report.error = "the permission for system audio recording is denied"
        link.publish(report)
        // What the hub does once a second, for two minutes.
        for _ in 0..<120 {
            clock.now += 1
            controller.poll()
            controller.setWanted(true)
        }
        #expect(launcher.launched.count == 1, "a live helper was started again \(launcher.launched.count - 1) time(s)")
        #expect(controller.state == .failed && controller.pid == 4242)
        #expect(controller.lastError?.contains("permission-denied") == true, "\(controller.lastError ?? "nil")")
        #expect(controller.permission == .denied)
        // Once it captures, it is running.
        link.publish(HelperReport(pid: 4242, mode: .capture, phase: .capturing, permission: .granted))
        controller.poll()
        #expect(controller.state == .running && controller.capturing && controller.lastError == nil)
        // When it ends, it is started again while wanted.
        launcher.running.remove(4242)
        controller.poll()
        #expect(launcher.launched.count == 2 && controller.state == .starting)
    }

    @Test func aFailedStartWaitsBeforeTheNextTry() {
        let launcher = FakeLauncher()
        launcher.fail = "no such application"
        let link = MemoryHelperLink()
        let clock = Clock()
        let controller = make(mayStart: true, launcher: launcher, link: link, clock: clock)
        controller.setWanted(true)
        #expect(controller.state == .failed && controller.lastError?.contains("no such application") == true)
        controller.setWanted(false)
        controller.setWanted(true)
        #expect(launcher.launched.count == 1, "not again within 30 s")
        clock.now += 31
        launcher.fail = nil
        controller.setWanted(false)
        controller.setWanted(true)
        #expect(launcher.launched.count == 2 && controller.state == .starting)
    }

    @Test func aHelperThatNeverReportsHasFailedToStart() {
        let launcher = FakeLauncher()
        let link = MemoryHelperLink()
        let clock = Clock()
        let controller = make(mayStart: true, launcher: launcher, link: link, clock: clock)
        controller.setWanted(true)
        launcher.running = []
        clock.now += 16
        controller.poll()
        #expect(controller.state == .failed && controller.lastError?.contains("did not report") == true)
    }

    @Test func aMissingHelperApplicationIsAFailureInTheState() async {
        let launcher = FakeLauncher()
        let controller = HelperController(files: files, mayStart: true, application: nil, agentPid: 321, launcher: launcher,
                                          link: MemoryHelperLink())
        controller.setWanted(true)
        #expect(controller.state == .failed && launcher.launched.isEmpty)
        #expect(controller.lastError?.contains("Driftglass Audio.app") == true)
        guard case .refused = await controller.requestPermission() else {
            Issue.record("no helper, no request")
            return
        }
    }

    @Test func thePermissionRequestStartsTheHelperInItsModeAndReturnsTheAnswer() async {
        let launcher = FakeLauncher()
        let link = MemoryHelperLink()
        launcher.onLaunch = { pid, arguments in
            #expect(arguments.last == "--request-permission")
            var answer = HelperReport(pid: pid, mode: .requestPermission, phase: .ended, permission: .granted)
            answer.requestOutcome = "granted"
            link.publish(answer)
            launcher.running.remove(pid)
        }
        let controller = make(mayStart: true, launcher: launcher, link: link)
        let outcome = await controller.requestPermission()
        #expect(outcome == .answered(.granted) && controller.permission == .granted)
        #expect(launcher.launched.count == 1 && link.permissionReports.isEmpty, "the answer file is removed once read")
    }

    @Test func aHelperThatEndsWithoutAnAnswerIsAFailure() async {
        let launcher = FakeLauncher()
        let link = MemoryHelperLink()
        launcher.onLaunch = { pid, _ in launcher.running.remove(pid) }
        let controller = make(mayStart: true, launcher: launcher, link: link)
        guard case .refused(let reason) = await controller.requestPermission() else {
            Issue.record("no answer, no outcome")
            return
        }
        #expect(reason.contains("without an answer"))
    }
}
