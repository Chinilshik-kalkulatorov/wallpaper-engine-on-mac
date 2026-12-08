import Foundation
import QuartzCore
import Testing
@testable import AgentCore
@testable import AgentRenderers
@testable import AudioCore

/// A renderer that only says whether it reads sound and counts what it is handed: the stand-in
/// for a scene whose host reports `readsAudio` (the second stage fills that from the host's
/// `stats`).
@MainActor
final class FakeAudioRenderer: WallpaperRenderer {
    let kind: String
    let presentation = RendererPresentation.layer(CALayer())
    var reads = false {
        didSet { if reads != oldValue { handler?() } }
    }
    var advancing = true
    var delivered: [[Float]] = []
    private var handler: (@MainActor () -> Void)?

    init(kind: String = "scene") {
        self.kind = kind
    }

    func prepare() async throws -> RendererLoadResult { RendererLoadResult() }
    func pause(keepPicture: Bool) { advancing = false }
    func resume() { advancing = true }
    var isAdvancing: Bool { advancing }
    var position: Double { 0 }
    var loopCount: Int { 0 }
    func applyProperties(changed: PropertyPayload, all: PropertyPayload) async throws {}
    func setMuted(_ muted: Bool) async throws -> MuteOutcome { .live }
    var optionSupport: OptionSupport { OptionSupport() }
    func setOptions(_ options: PlaybackOptions, changed: [String]) async throws -> OptionOutcome { OptionOutcome() }
    var wantsPointer: Bool { false }
    func pointerMoved(to point: CGPoint) {}
    var status: RendererStatus { RendererStatus(kind: kind) }
    func refreshStatus(limit: TimeInterval) async {}
    var failure: String? { nil }
    func checkHealth() async {}
    func targetChanged(_ target: RenderTarget) {}
    func teardown() {}
    var readsAudio: Bool { reads }
    func deliverAudio(_ values: [Float]) { delivered.append(values) }
    func setAudioChangeHandler(_ handler: @escaping @MainActor () -> Void) { self.handler = handler }
}

/// The hub with stand-ins: demand from a scene, the grace, the helper started (or not) through
/// a launcher that starts nothing.
@Suite("Audio hub", .serialized)
@MainActor
struct AudioHubTests {
    func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func provider(_ renderer: FakeAudioRenderer, display: UInt32 = 1, hostPid: Int32? = nil) -> @MainActor () -> [AudioHub.Consumer] {
        { [weak renderer] in
            guard let renderer else { return [] }
            let asking = renderer.readsAudio && renderer.isAdvancing
            // A scene takes no values from the agent: its host reads the ring itself.
            return [AudioHub.Consumer(display: display, asking: asking, listener: nil, hostPid: hostPid)]
        }
    }

    @Test func aSceneThatReadsTheSpectrumMakesDemandAndAPauseEndsItAfterTheGrace() async {
        let scene = FakeAudioRenderer()
        let hub = AudioHub(configuration: AudioHub.Configuration(source: .testSweep, synthetic: .sweep(dBFS: -6)))
        defer { hub.shutdown() }
        hub.provider = provider(scene, display: 7)
        scene.setAudioChangeHandler { hub.refresh() }
        hub.refresh()
        #expect(!hub.status().wanted && hub.status().demand.isEmpty && !hub.status().capturing)
        // The host reports that the scene reads the spectrum.
        scene.reads = true
        #expect(hub.status().demand == [7] && hub.status().wanted)
        await pause(0.4)
        var status = hub.status()
        #expect(status.capturing && status.source == "test-sweep" && status.frames > 10_000, "\(status)")
        #expect(scene.delivered.isEmpty, "a scene gets nothing from the agent")
        // Paused: no demand, capture goes on for 3 s.
        scene.pause(keepPicture: true)
        hub.refresh()
        status = hub.status()
        #expect(status.demand.isEmpty && status.wanted && status.capturing)
        await pause(2.5)
        #expect(hub.status().capturing, "still within the grace")
        // The grace ends at 3 s on a timer of its own (before 2026-11-28 only the housekeeping
        // second ended it, up to 1 s late, and this check raced it).
        await pause(1.2)
        status = hub.status()
        #expect(!status.wanted && !status.capturing, "\(status)")
        // Playing again within nothing: back.
        scene.resume()
        hub.refresh()
        await pause(0.3)
        #expect(hub.status().capturing)
        // A scene that stops reading: the same grace.
        scene.reads = false
        #expect(hub.status().demand.isEmpty && hub.status().wanted)
    }

    @Test func theRuleOffStopsCaptureAtOnce() async {
        let scene = FakeAudioRenderer()
        scene.reads = true
        let hub = AudioHub(configuration: AudioHub.Configuration(source: .testTone, synthetic: .tone(frequencies: [95], dBFS: -6)))
        defer { hub.shutdown() }
        hub.provider = provider(scene)
        hub.refresh()
        await pause(0.3)
        #expect(hub.status().capturing && hub.status().level > 0.5)
        hub.setRule(.off)
        let status = hub.status()
        #expect(!status.wanted && !status.capturing && status.level == 0 && status.rule == "off")
        #expect(status.demand == [1], "the display still asks; the rule says no")
    }

    /// With the system source the hub writes the wanted flag and starts the helper through the
    /// launcher, with the scene hosts to leave out; it reports what the helper reports.
    @Test func theSystemSourceStartsTheHelperThroughTheLauncherOnlyWhenWanted() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dg-hub-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let launcher = RecordingLauncher()
        let helper = HelperController(files: AudioFiles(directory: directory), mayStart: true,
                                      application: URL(fileURLWithPath: "/nowhere/Driftglass Audio.app"), agentPid: 99, launcher: launcher)
        let hub = AudioHub(configuration: AudioHub.Configuration(source: .system, helper: helper))
        let scene = FakeAudioRenderer()
        hub.provider = provider(scene, hostPid: 4321)
        hub.refresh()
        #expect(launcher.arguments.isEmpty, "nothing asks: nothing started")
        scene.setAudioChangeHandler { hub.refresh() }
        scene.reads = true
        #expect(launcher.arguments == [["--ring", directory.appendingPathComponent("pcm.ring").path, "--agent-pid", "99", "--capture"]])
        let control = try #require(JSONFile.read(HelperControl.self, from: AudioFiles(directory: directory).control))
        #expect(control.wanted && control.excludePids == [4321] && control.agentPid == 99)
        var status = hub.status()
        #expect(status.source == "system" && status.helper == "starting" && !status.capturing)
        // The helper reports.
        var report = HelperReport(pid: 777, mode: .capture, phase: .capturing, permission: .granted)
        report.sampleRate = 44_100
        report.channels = 2
        report.frames = 1234
        try JSONFile.write(report, to: AudioFiles(directory: directory).status)
        helper.poll()
        status = hub.status()
        #expect(status.helper == "running" && status.helperPid == 777 && status.capturing && status.permission == "granted")
        #expect(status.sampleRate == 44_100 && status.frames == 1234 && status.summary == .listening)
        hub.shutdown()
        let last = try #require(JSONFile.read(HelperControl.self, from: AudioFiles(directory: directory).control))
        #expect(last.quit && !last.wanted, "the helper is told to end with the agent")
        #expect(launcher.arguments.count == 1)
    }

    /// Review of 2026-11-28: with no source (no ring at all) a page that registered a listener
    /// still gets the contract's 128 zeros once a second.
    @Test func aListenerOfAnAgentWithoutASourceGetsZerosOnceASecond() async {
        let page = FakeAudioRenderer(kind: "web")
        page.reads = true
        let hub = AudioHub(configuration: AudioHub.Configuration(source: .none))
        defer { hub.shutdown() }
        hub.provider = { [weak page] in
            guard let page else { return [] }
            return [AudioHub.Consumer(display: 1, asking: page.isAdvancing, listener: page)]
        }
        hub.refresh()
        #expect(hub.ringPath == nil)
        await pause(2.4)
        #expect(page.delivered.count >= 2 && page.delivered.count <= 4, "\(page.delivered.count) calls in 2.4 s")
        #expect(page.delivered.allSatisfy { $0.count == 128 && $0.allSatisfy { $0 == 0 } })
        #expect(hub.status().source == "none" && !hub.status().capturing)
    }

    @Test func anAgentWithoutTheSystemSourceRefusesThePermissionRequest() async {
        let hub = AudioHub(configuration: AudioHub.Configuration(source: .testTone, synthetic: .tone(frequencies: [95], dBFS: -6)))
        defer { hub.shutdown() }
        let failure = await hub.requestPermission()
        #expect(failure?.code == .audioUnavailable)
    }
}

/// Starts nothing; remembers the arguments and says the process lives.
@MainActor
final class RecordingLauncher: HelperLauncher {
    var arguments: [[String]] = []
    func launch(application: URL, arguments: [String], completion: @escaping @MainActor (Result<Int32, Error>) -> Void) {
        self.arguments.append(arguments)
        completion(.success(777))
    }
    func isRunning(pid: Int32) -> Bool { pid == 777 }
}
