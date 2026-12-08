import CoreAudio
import Foundation
import Testing
@testable import AudioCapture
@testable import AudioCore

/// The helper's life, its permission functions and its I/O procedure, with fakes: the real TCC
/// functions are never called, no helper application is started, no tap made.
@Suite("Audio helper")
@MainActor
struct HelperTests {
    static let agent: Int32 = 9001
    let ring = URL(fileURLWithPath: "/tmp/never-written/audio/pcm.ring")

    struct Parts {
        let runtime: HelperRuntime
        let link: MemoryHelperLink
        let backend: FakeTapBackend
        let clock: ManualClock
        let processes: FakeProcesses
        let tcc: FakeTCC
        let engine: CaptureEngine?
        let exits: Box
    }

    final class Box {
        var statuses: [Int32] = []
    }

    func make(mode: HelperMode, preflight: Int = 2, answer: Bool? = true) -> Parts {
        let link = MemoryHelperLink()
        let backend = FakeTapBackend()
        let clock = ManualClock()
        let processes = FakeProcesses()
        processes.alive = [Self.agent]
        let tcc = FakeTCC()
        tcc.preflightValue = preflight
        tcc.answer = answer
        let permission = PermissionAccess(mode: mode, functions: tcc.functions)
        let meter = mode == .capture ? PCMMeter() : nil
        let engine = mode == .capture ? CaptureEngine(backend: backend, sink: meter!, clock: clock, permission: { permission.preflight() }) : nil
        let exits = Box()
        let runtime = HelperRuntime(arguments: HelperArguments(ring: ring, agentPid: Self.agent, mode: mode), link: link, engine: engine,
                                    meter: meter, permission: permission, clock: clock, processes: processes,
                                    exit: { exits.statuses.append($0) })
        return Parts(runtime: runtime, link: link, backend: backend, clock: clock, processes: processes, tcc: tcc, engine: engine, exits: exits)
    }

    // MARK: Arguments

    @Test func theCommandLineNamesTheRingTheAgentAndTheMode() throws {
        let capture = try HelperArguments.parse(["--ring", "/a/audio/pcm.ring", "--agent-pid", "123", "--capture"])
        #expect(capture == HelperArguments(ring: URL(fileURLWithPath: "/a/audio/pcm.ring"), agentPid: 123, mode: .capture))
        let request = try HelperArguments.parse(["-psn_0_12345", "--ring", "/a/pcm.ring", "--request-permission", "--agent-pid", "77",
                                                 "-NSDocumentRevisionsDebugMode", "YES"])
        #expect(request.mode == .requestPermission && request.agentPid == 77)
        #expect(try HelperArguments.parse(["--ring", "/r", "--agent-pid", "5"]).mode == .capture, "capture is the default")
        #expect(throws: HelperArguments.Invalid.self) { try HelperArguments.parse(["--ring", "relative", "--agent-pid", "5"]) }
        #expect(throws: HelperArguments.Invalid.self) { try HelperArguments.parse(["--ring", "/r"]) }
        #expect(throws: HelperArguments.Invalid.self) { try HelperArguments.parse(["--ring", "/r", "--agent-pid", "1"]) }
        #expect(throws: HelperArguments.Invalid.self) { try HelperArguments.parse(["--ring", "/r", "--agent-pid", "5", "--record"]) }
        #expect(AudioFiles(ring: capture.ring).status.path == "/a/audio/helper-status.json")
    }

    // MARK: Capture mode

    @Test func theCaptureHelperFollowsTheWantedFlagAndReports() {
        let parts = make(mode: .capture)
        parts.runtime.start()
        // The fake preflight answers 2, which the helper reads while the permission of
        // Driftglass.app is on: unknown until sound proves it.
        #expect(parts.link.reports.first?.phase == .starting && parts.link.reports.first?.permission == .unknown)
        parts.clock.advance(1)
        #expect(parts.backend.opens == 0, "nothing is wanted yet")
        #expect(parts.link.reports.last?.phase == .idle)
        parts.link.control = HelperControl(wanted: true, agentPid: Self.agent, excludePids: [555], serial: 1)
        parts.clock.advance(0.3)
        #expect(parts.backend.opens == 1 && parts.backend.excluded.last == [555, Self.agent])
        #expect(parts.link.reports.last?.phase == .capturing && parts.link.reports.last?.sampleRate == 48_000 && parts.link.reports.last?.channels == 2)
        parts.link.control = HelperControl(wanted: false, agentPid: Self.agent, serial: 2)
        parts.clock.advance(0.3)
        #expect(parts.backend.closes == 1 && parts.link.reports.last?.phase == .idle)
        #expect(parts.tcc.requests == 0 && parts.exits.statuses.isEmpty)
    }

    @Test func aFlagWrittenForAnotherAgentIsNoWish() {
        let parts = make(mode: .capture)
        parts.runtime.start()
        parts.link.control = HelperControl(wanted: true, agentPid: 1234, serial: 1)
        parts.clock.advance(1)
        #expect(parts.backend.opens == 0)
    }

    @Test func theHelperEndsWithItsAgent() {
        let parts = make(mode: .capture)
        parts.runtime.start()
        parts.link.control = HelperControl(wanted: true, agentPid: Self.agent, serial: 1)
        parts.clock.advance(0.3)
        #expect(parts.backend.opens == 1)
        parts.processes.end(Self.agent)
        #expect(parts.exits.statuses == [0] && parts.backend.closes == 1, "the tap is released before it ends")
        #expect(parts.link.reports.last?.phase == .ended)
        #expect(parts.runtime.finished == "the agent ended")
    }

    @Test func aHelperWhoseAgentIsGoneEndsAtOnce() {
        let parts = make(mode: .capture)
        parts.processes.alive = []
        parts.runtime.start()
        #expect(parts.exits.statuses == [0] && parts.backend.opens == 0)
    }

    @Test func theAgentCanAskItToEnd() {
        let parts = make(mode: .capture)
        parts.runtime.start()
        parts.link.control = HelperControl(wanted: true, agentPid: Self.agent, serial: 1)
        parts.clock.advance(0.3)
        parts.link.control = HelperControl(wanted: false, quit: true, agentPid: Self.agent, serial: 2)
        parts.clock.advance(0.3)
        #expect(parts.exits.statuses == [0] && parts.backend.closes == 1)
    }

    @Test func itEndsAfterTenMinutesWithoutDemand() {
        let parts = make(mode: .capture)
        parts.runtime.start()
        parts.link.control = HelperControl(wanted: true, agentPid: Self.agent, serial: 1)
        parts.clock.advance(100)
        parts.link.control = HelperControl(wanted: false, agentPid: Self.agent, serial: 2)
        parts.clock.advance(599)
        #expect(parts.exits.statuses.isEmpty, "not before ten minutes")
        parts.clock.advance(2)
        #expect(parts.exits.statuses == [0] && parts.runtime.finished == "10 minutes without demand")
    }

    @Test func aDeniedPermissionIsReportedAndNothingCaptured() {
        let parts = make(mode: .capture, preflight: 1)
        parts.runtime.start()
        parts.link.control = HelperControl(wanted: true, agentPid: Self.agent, serial: 1)
        parts.clock.advance(1.1)
        #expect(parts.backend.opens == 0)
        let report = parts.link.reports.last
        #expect(report?.permission == .denied && report?.phase == .failed && report?.errorCode == "permission-denied")
    }

    /// The capture helper never calls TCCAccessRequest, whatever happens: wanted, failed,
    /// denied, not determined.
    @Test func onlyTheRequestModeEverCallsTCCAccessRequest() {
        for preflight in [0, 1, 2, 7] {
            let parts = make(mode: .capture, preflight: preflight)
            parts.runtime.start()
            parts.link.control = HelperControl(wanted: true, agentPid: Self.agent, serial: 1)
            parts.clock.advance(20)
            parts.processes.end(Self.agent)
            #expect(parts.tcc.requests == 0, "preflight \(preflight)")
            #expect(parts.tcc.preflights > 0)
        }
        let request = make(mode: .requestPermission)
        request.runtime.start()
        #expect(request.tcc.requests == 1)
    }

    // MARK: Request mode

    @Test func theRequestModeAsksOnceReportsTheAnswerAndEnds() async {
        let parts = make(mode: .requestPermission, preflight: 2, answer: false)
        parts.runtime.start()
        #expect(parts.tcc.requests == 1)
        #expect(parts.link.permissionReports.first?.phase == .requesting)
        // The answer comes back through the main queue.
        for _ in 0..<50 where parts.exits.statuses.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
        let last = parts.link.permissionReports.last
        #expect(last?.phase == .ended && last?.permission == .denied && last?.requestOutcome == "denied")
        #expect(parts.exits.statuses == [0] && parts.backend.opens == 0)
    }

    /// Review of 2026-11-28: a prompt left unanswered does not keep the request helper. It ends
    /// after the agent's limit with the outcome `failed` and the reason, and at once when the
    /// agent says `quit`.
    @Test func anUnansweredRequestEndsAfterTheLimitOrWhenTheAgentSaysQuit() {
        #expect(HelperRuntime.requestLimit == HelperController.requestLimit)
        let waiting = make(mode: .requestPermission, preflight: 2, answer: nil)
        waiting.runtime.start()
        #expect(waiting.tcc.requests == 1)
        waiting.clock.advance(HelperRuntime.requestLimit - 1)
        #expect(waiting.exits.statuses.isEmpty, "not before the limit")
        waiting.clock.advance(2)
        #expect(waiting.exits.statuses == [0])
        let last = waiting.link.permissionReports.last
        #expect(last?.phase == .ended && last?.requestOutcome == "failed" && last?.error?.contains("no answer") == true)

        let quitting = make(mode: .requestPermission, preflight: 2, answer: nil)
        quitting.runtime.start()
        quitting.clock.advance(5)
        // A quit written for another agent is no wish of this one's.
        quitting.link.control = HelperControl(wanted: false, quit: true, agentPid: 1234, serial: 1)
        quitting.clock.advance(1)
        #expect(quitting.exits.statuses.isEmpty)
        quitting.link.control = HelperControl(wanted: false, quit: true, agentPid: Self.agent, serial: 2)
        quitting.clock.advance(0.3)
        #expect(quitting.exits.statuses == [0] && quitting.runtime.finished == "the agent asked the helper to end")
        #expect(quitting.link.permissionReports.last?.requestOutcome == "failed")
        #expect(quitting.tcc.requests == 1, "asked once, never again")
    }

    @Test func aGrantedPermissionIsNotAskedForAgain() {
        let parts = make(mode: .requestPermission, preflight: 0)
        parts.runtime.start()
        #expect(parts.tcc.requests == 0)
        #expect(parts.link.permissionReports.last?.requestOutcome == "granted" && parts.exits.statuses == [0])
    }

    @Test func aMissingRequestFunctionIsAnAnswerNotACrash() async {
        let link = MemoryHelperLink()
        let processes = FakeProcesses()
        processes.alive = [Self.agent]
        let exits = Box()
        let permission = PermissionAccess(mode: .requestPermission, functions: TCCFunctions(preflight: nil, request: nil))
        let runtime = HelperRuntime(arguments: HelperArguments(ring: ring, agentPid: Self.agent, mode: .requestPermission), link: link,
                                    engine: nil, meter: nil, permission: permission, clock: ManualClock(), processes: processes,
                                    exit: { exits.statuses.append($0) })
        runtime.start()
        for _ in 0..<50 where exits.statuses.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
        let last = link.permissionReports.last
        #expect(last?.requestOutcome == "failed" && last?.errorCode == "request-unavailable" && last?.permission == .unknown)
    }

    @Test func permissionAccessRefusesToAskOutsideTheRequestMode() {
        let tcc = FakeTCC()
        let capture = PermissionAccess(mode: .capture, functions: tcc.functions)
        final class Outcome: @unchecked Sendable {
            var granted: Bool? = true
            var reason: String?
        }
        let outcome = Outcome()
        capture.request { outcome.granted = $0; outcome.reason = $1 }
        #expect(tcc.requests == 0 && outcome.granted == nil && outcome.reason?.contains("--request-permission") == true)
        let request = PermissionAccess(mode: .requestPermission, functions: tcc.functions)
        request.request { outcome.granted = $0; outcome.reason = $1 }
        #expect(tcc.requests == 1 && outcome.granted == true)
        #expect(TCCFunctions.permission(fromPreflight: 0) == .granted && TCCFunctions.permission(fromPreflight: 1) == .denied)
        // 2 is what the helper reads while the permission of Driftglass.app is on (2026-11-29).
        #expect(TCCFunctions.permission(fromPreflight: 2) == .unknown && TCCFunctions.permission(fromPreflight: -3) == .unknown)
        #expect(PermissionAccess(mode: .capture, functions: TCCFunctions(preflight: nil, request: nil)).preflight() == .unknown)
    }

    // MARK: The I/O procedure's copy

    /// Builds a buffer list of float buffers (each with its channel count) and hands it to the
    /// context as the I/O procedure would.
    func deliver(_ buffers: [(channels: Int, samples: [Float])], tapBuffers: Int? = nil) -> [Float] {
        let sink = CollectingSink()
        let context = IOContext(sink: sink, tapBuffers: tapBuffers ?? buffers.count)
        let list = AudioBufferList.allocate(maximumBuffers: buffers.count)
        var storage: [UnsafeMutablePointer<Float>] = []
        for (index, buffer) in buffers.enumerated() {
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: buffer.samples.count)
            pointer.initialize(from: buffer.samples, count: buffer.samples.count)
            storage.append(pointer)
            list[index] = AudioBuffer(mNumberChannels: UInt32(buffer.channels), mDataByteSize: UInt32(buffer.samples.count * 4),
                                      mData: UnsafeMutableRawPointer(pointer))
        }
        context.deliver(UnsafePointer(list.unsafePointer))
        #expect(context.calls.load(ordering: .relaxed) == 1)
        storage.forEach { $0.deallocate() }
        free(list.unsafeMutablePointer)
        withExtendedLifetime(sink) {}
        return sink.frames
    }

    @Test func theIOProcedureCopiesEveryLayoutIntoInterleavedStereo() {
        // Interleaved stereo: as it is.
        #expect(deliver([(2, [0.1, 0.2, 0.3, 0.4])]) == [0.1, 0.2, 0.3, 0.4])
        // Mono: the channel on both sides.
        #expect(deliver([(1, [0.5, -0.5])]) == [0.5, 0.5, -0.5, -0.5])
        // One buffer per channel.
        #expect(deliver([(1, [0.1, 0.2]), (1, [0.7, 0.8])]) == [0.1, 0.7, 0.2, 0.8])
        // Four interleaved channels: the first two.
        #expect(deliver([(4, [1, 2, 3, 4, 5, 6, 7, 8])]) == [1, 2, 5, 6])
        // More frames than one chunk of the scratch buffer.
        let long = (0..<(IOContext.chunkFrames * 2 + 5)).map { Float($0) }
        let out = deliver([(1, long)])
        #expect(out.count == long.count * 2 && out[out.count - 2] == long.last && out[out.count - 1] == long.last)
        // A buffer without data is dropped.
        #expect(deliver([(0, [])]).isEmpty)
    }

    /// Review of 2026-11-28: an aggregate device that held a real device would put that
    /// device's input streams (a headset's microphone) before the tap's in the list. The I/O
    /// procedure takes only the tap's buffers, the last ones, never buffer 0 and 1 by position.
    @Test func theIOProcedureReadsOnlyTheTapsBuffersNeverAForeignInputBeforeThem() {
        let microphone: [Float] = [0.9, 0.9, 0.9]
        // An interleaved stereo tap after a mono input buffer.
        #expect(deliver([(1, microphone), (2, [0.1, 0.2, 0.3, 0.4])], tapBuffers: 1) == [0.1, 0.2, 0.3, 0.4])
        // A non-interleaved tap (one buffer per side) after a stereo input buffer.
        #expect(deliver([(2, [0.9, 0.9, 0.9, 0.9]), (1, [0.1, 0.2]), (1, [0.7, 0.8])], tapBuffers: 2) == [0.1, 0.7, 0.2, 0.8])
        // Fewer buffers than the tap fills: nothing is read.
        #expect(deliver([(1, [0.1, 0.2])], tapBuffers: 2).isEmpty)
    }

    /// The private aggregate device carries the tap and nothing else: no sub-device list and no
    /// main sub-device, so no stream of a real device (an input above all) is part of it. Only
    /// the dictionary is built here; no Core Audio object is made.
    @Test func theAggregateDeviceHoldsTheTapAndNoDeviceOfTheSystem() {
        let uuid = UUID()
        let description = CoreAudioTap.aggregateDescription(name: "Driftglass", uid: "local.test", tapUUID: uuid)
        #expect(description[kAudioAggregateDeviceSubDeviceListKey] == nil)
        #expect(description[kAudioAggregateDeviceMainSubDeviceKey] == nil)
        #expect(description[kAudioAggregateDeviceClockDeviceKey] == nil)
        #expect(description[kAudioAggregateDeviceIsPrivateKey] as? Bool == true)
        #expect(description[kAudioAggregateDeviceTapAutoStartKey] as? Bool == true)
        let taps = description[kAudioAggregateDeviceTapListKey] as? [[String: Any]]
        #expect(taps?.count == 1 && taps?.first?[kAudioSubTapUIDKey] as? String == uuid.uuidString)
        // The tap's buffers: one interleaved, or one per channel.
        var format = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
                                                 mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        #expect(CoreAudioTap.tapBuffers(for: format) == 1)
        format.mFormatFlags |= kAudioFormatFlagIsNonInterleaved
        #expect(CoreAudioTap.tapBuffers(for: format) == 2)
    }
}
