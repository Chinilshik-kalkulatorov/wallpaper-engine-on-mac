import Foundation
import Testing
@testable import AudioCapture
@testable import AudioCore

/// Everything around the tap, with a fake Core Audio and a clock moved by hand: no tap is made,
/// no device started, no permission asked.
@Suite("Audio capture engine")
@MainActor
struct CaptureEngineTests {
    let backend = FakeTapBackend()
    let clock = ManualClock()
    let sink = CollectingSink()

    func makeEngine(permission: @escaping () -> AudioPermission = { .notDetermined }) -> CaptureEngine {
        CaptureEngine(backend: backend, sink: sink, clock: clock, permission: permission)
    }

    @Test func itCapturesWhileWantedAndReleasesWhenNot() {
        let engine = makeEngine()
        #expect(engine.phase == .idle && backend.opens == 0 && !backend.watching)
        engine.excludePids = [77]
        engine.setWanted(true)
        #expect(engine.phase == .capturing && backend.opens == 1 && backend.watching && backend.excluded == [[77]])
        #expect(engine.format == PCMFormat(sampleRate: 48_000, sourceChannels: 2))
        engine.setWanted(true)
        #expect(backend.opens == 1, "the same wish twice opens nothing more")
        engine.setWanted(false)
        #expect(engine.phase == .idle && backend.closes == 1 && !backend.watching && engine.format == nil)
        clock.advance(30)
        #expect(backend.opens == 1, "nothing starts by itself")
    }

    @Test func aDeniedPermissionCapturesNothingAndIsLookedAtAgain() {
        var answer = AudioPermission.denied
        let engine = makeEngine { answer }
        engine.setWanted(true)
        #expect(engine.phase == .failed && engine.errorCode == .permissionDenied && backend.opens == 0)
        clock.advance(12)
        #expect(backend.opens == 0, "still denied")
        answer = .granted
        clock.advance(5)
        #expect(engine.phase == .capturing && backend.opens == 1 && engine.errorCode == nil)
    }

    @Test func aStartThatTimesOutIsTriedOnceMoreFresh() {
        backend.openFailures = [TapError(.startTimeout, step: "AudioDeviceStart", status: TapError.startTimeoutStatus)]
        let engine = makeEngine()
        engine.setWanted(true)
        #expect(backend.opens == 2 && engine.phase == .capturing)

        let other = FakeTapBackend()
        other.openFailures = [TapError(.startTimeout, step: "AudioDeviceStart", status: TapError.startTimeoutStatus),
                              TapError(.startTimeout, step: "AudioDeviceStart", status: TapError.startTimeoutStatus)]
        let second = CaptureEngine(backend: other, sink: sink, clock: clock, permission: { .granted })
        second.setWanted(true)
        #expect(other.opens == 2, "one fresh retry, not more")
        #expect(second.phase == .failed && second.errorCode == .startTimeout)
        #expect(second.error?.contains("after one fresh retry") == true)
    }

    @Test func anotherFailureIsNotRetriedAndEndsInTheState() {
        backend.openFailures = [TapError(.aggregateFailed, step: "AudioHardwareCreateAggregateDevice", status: -50)]
        let engine = makeEngine()
        engine.setWanted(true)
        #expect(backend.opens == 1 && engine.phase == .failed && engine.errorCode == .aggregateFailed)
        #expect(engine.error?.contains("AudioHardwareCreateAggregateDevice failed with status -50") == true)
        // The next change of the wanted flag tries again.
        engine.setWanted(false)
        engine.setWanted(true)
        #expect(backend.opens == 2 && engine.phase == .capturing)
    }

    @Test func aDeviceChangeRebuildsOnce300msAfterTheLastChange() {
        let engine = makeEngine()
        engine.setWanted(true)
        #expect(backend.opens == 1)
        // A Bluetooth device announces its switch three times.
        backend.deviceChanged()
        clock.advance(0.1)
        backend.deviceChanged()
        clock.advance(0.2)
        backend.deviceChanged()
        clock.advance(0.29)
        #expect(backend.opens == 1, "not before 300 ms of quiet")
        clock.advance(0.02)
        #expect(backend.opens == 2 && backend.closes == 1, "one full rebuild: closed, then made anew")
        #expect(engine.rebuilds == 1 && engine.phase == .capturing)
    }

    @Test func aDeviceChangeNeverStartsAStoppedTap() {
        let engine = makeEngine()
        engine.setWanted(true)
        engine.setWanted(false)
        backend.deviceChanged()
        clock.advance(1)
        #expect(backend.opens == 1 && engine.rebuilds == 0)
        // Nor one that waits for the permission.
        var answer = AudioPermission.denied
        let waiting = CaptureEngine(backend: backend, sink: sink, clock: clock, permission: { answer })
        waiting.setWanted(true)
        backend.deviceChanged()
        clock.advance(1)
        #expect(backend.opens == 1 && waiting.rebuilds == 0)
        answer = .granted
        clock.advance(5)
        #expect(backend.opens == 2)
    }

    @Test func aRebuildThatFailsIsTriedAfterHalfOneAndOneAndAHalfSeconds() {
        let engine = makeEngine()
        engine.setWanted(true)
        let failure = TapError(.tapFailed, step: "AudioHardwareCreateProcessTap", status: 1)
        backend.openFailures = [failure, failure, failure, failure]
        backend.deviceChanged()
        clock.advance(0.3)
        #expect(backend.opens == 2 && engine.phase == .failed && engine.errorCode == .rebuildFailed)
        clock.advance(0.5)
        #expect(backend.opens == 3)
        clock.advance(1)
        #expect(backend.opens == 4)
        clock.advance(1.5)
        #expect(backend.opens == 5 && engine.phase == .failed && engine.errorCode == .rebuildFailed)
        #expect(engine.error?.contains("after 3 more tries") == true)
        clock.advance(60)
        #expect(backend.opens == 5, "it waits for the next change of the wish")
    }

    @Test func aNewerDeviceChangeReplacesPendingRetries() {
        // (The output device is idle, so the stall watch stays out of it.)
        backend.outputRunning = false
        let engine = makeEngine()
        engine.setWanted(true)
        let failure = TapError(.tapFailed, step: "AudioHardwareCreateProcessTap", status: 1)
        backend.openFailures = [failure]
        backend.deviceChanged()
        clock.advance(0.3)
        #expect(backend.opens == 2 && engine.phase == .failed)
        // While the retry after 0.5 s waits, the device changes again: its own rebuild.
        backend.deviceChanged()
        clock.advance(0.31)
        #expect(backend.opens == 3 && engine.phase == .capturing)
        clock.advance(5)
        #expect(backend.opens == 3, "the old retry was dropped")
    }

    @Test func aTapThatStopsBeingCalledIsRebuiltAtMostThreeTimesAMinute() {
        let engine = makeEngine()
        engine.setWanted(true)
        // Healthy: called, silent or not.
        for _ in 0..<5 {
            backend.call(10)
            clock.advance(1)
        }
        #expect(engine.stallRebuilds == 0)
        // No calls while the output device is idle: nothing is expected, nothing rebuilt.
        backend.outputRunning = false
        clock.advance(10)
        #expect(engine.stallRebuilds == 0 && backend.opens == 1)
        // No calls while it runs: rebuilt once after 3 s.
        backend.outputRunning = true
        clock.advance(2.5)
        #expect(engine.stallRebuilds == 0)
        clock.advance(1)
        #expect(engine.stallRebuilds == 1 && backend.opens == 2 && backend.closes == 1)
        // The new tap stalls too: rebuilt twice more within the minute, then left alone.
        clock.advance(4)
        clock.advance(4)
        #expect(engine.stallRebuilds == 3 && backend.opens == 4)
        clock.advance(8)
        #expect(engine.stallRebuilds == 3 && backend.opens == 4, "a fourth stall within a minute is left alone")
        #expect(engine.errorCode == .stallLimit && engine.phase == .capturing)
        // A change of the wanted flag starts afresh.
        engine.setWanted(false)
        engine.setWanted(true)
        clock.advance(4)
        #expect(engine.stallRebuilds == 4)
    }

    @Test func aStallAllowanceComesBackAfterAMinute() {
        let engine = makeEngine()
        engine.setWanted(true)
        clock.advance(3.5)
        clock.advance(4)
        clock.advance(4)
        #expect(engine.stallRebuilds == 3)
        // Calls again for a while.
        for _ in 0..<70 {
            backend.call()
            clock.advance(1)
        }
        clock.advance(4)
        #expect(engine.stallRebuilds == 4, "the window of a minute has passed")
    }

    @Test func aTeardownThatFailsEndsInTheState() {
        let engine = makeEngine()
        engine.setWanted(true)
        backend.closeFailure = TapError(.teardownFailed, step: "AudioHardwareDestroyAggregateDevice", status: -1)
        engine.setWanted(false)
        #expect(engine.phase == .failed && engine.errorCode == .teardownFailed)
        #expect(engine.error?.contains("AudioHardwareDestroyAggregateDevice") == true)
    }

    /// The first start: macOS shows its prompt when the tap's device starts, so the tap is made
    /// before the owner answers. Once he allows it, the tap is rebuilt once (a tap made before
    /// the grant may go on giving silence), and never again for it.
    @Test func aTapOpenedBeforeTheGrantIsRebuiltOnceWhenThePermissionComes() {
        backend.outputRunning = false  // no stall rebuilds in this test: no call is expected
        var answer = AudioPermission.notDetermined
        let engine = makeEngine { answer }
        engine.setWanted(true)
        #expect(backend.opens == 1 && engine.phase == .capturing)
        clock.advance(6)
        #expect(backend.opens == 1, "not answered yet: the tap is left alone")
        answer = .granted
        clock.advance(2.5)
        #expect(backend.opens == 2 && backend.closes == 1, "rebuilt once the permission reads granted")
        #expect(engine.phase == .capturing && engine.rebuilds == 1)
        clock.advance(30)
        #expect(backend.opens == 2 && engine.rebuilds == 1, "never again for the same grant")
    }

    @Test func aTapOpenedWithThePermissionIsNotRebuiltForIt() {
        backend.outputRunning = false
        let engine = makeEngine { .granted }
        engine.setWanted(true)
        clock.advance(30)
        #expect(backend.opens == 1 && engine.rebuilds == 0)
    }

    /// The owner refuses the prompt: the tap is released and the denial reported, then looked at
    /// every 5 s as at a start; a later grant in System Settings starts the tap again.
    @Test func aRefusalWhileTheTapRunsReleasesItAndAGrantLaterStartsItAgain() {
        backend.outputRunning = false
        var answer = AudioPermission.notDetermined
        let engine = makeEngine { answer }
        engine.setWanted(true)
        #expect(backend.opens == 1)
        answer = .denied
        clock.advance(2.5)
        #expect(backend.closes == 1 && !engine.hasSession)
        #expect(engine.phase == .failed && engine.errorCode == .permissionDenied)
        clock.advance(20)
        #expect(backend.opens == 1, "nothing is opened while it stays denied")
        answer = .granted
        clock.advance(5)
        #expect(backend.opens == 2 && engine.phase == .capturing && engine.errorCode == nil)
        clock.advance(30)
        #expect(backend.opens == 2, "opened with the permission: no rebuild for it")
    }

    /// A tap that is called but gives nothing but zeros while the output device runs (made before
    /// the permission, which the helper cannot read) is rebuilt after 5 s, then after 15 s, 60 s
    /// and every 300 s; once a tap delivers sound, the permission is proven and silence is left
    /// alone.
    @Test func aTapThatGivesOnlyZerosIsRebuiltWithGrowingPausesUntilSoundComes() {
        backend.sessionsHearSound = false
        let engine = makeEngine { .unknown }
        engine.setWanted(true)
        func run(_ seconds: Int) {
            for _ in 0..<seconds {
                backend.call(10)
                clock.advance(1)
            }
        }
        run(4)
        #expect(backend.opens == 1 && engine.silenceRebuilds == 0)
        run(2)
        #expect(backend.opens == 2 && engine.silenceRebuilds == 1, "rebuilt after 5 s of zeros")
        run(14)
        #expect(backend.opens == 2, "the next one waits 15 s")
        run(3)
        #expect(backend.opens == 3 && engine.silenceRebuilds == 2)
        #expect(!engine.soundHeard)
        // The owner allows it: the next tap delivers sound.
        backend.sessionsHearSound = true
        run(62)
        #expect(backend.opens == 4 && engine.silenceRebuilds == 3, "rebuilt once more after 60 s, and that tap has sound")
        #expect(engine.soundHeard && engine.phase == .capturing)
        run(400)
        #expect(backend.opens == 4, "a tap that delivered sound is never rebuilt for silence")
    }

    @Test func zerosWhileTheOutputDeviceIsIdleRebuildNothing() {
        backend.sessionsHearSound = false
        backend.outputRunning = false
        let engine = makeEngine { .unknown }
        engine.setWanted(true)
        for _ in 0..<120 {
            backend.call(10)
            clock.advance(1)
        }
        #expect(backend.opens == 1 && engine.silenceRebuilds == 0 && !engine.soundHeard)
    }

    @Test func theStatusOfATapErrorIsReadable() {
        let timeout = TapError(.startTimeout, step: "AudioDeviceStart", status: TapError.startTimeoutStatus)
        #expect(timeout.isStartTimeout && timeout.description.contains("MACH_RCV_TIMED_OUT"))
        let fourCC = TapError(.tapFailed, step: "x", status: 0x7768_6F3F)  // 'who?'
        #expect(fourCC.description.contains("'who?'"))
    }
}
