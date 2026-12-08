import AudioCore
import CoreAudio
import Foundation
import Synchronization

// The real capture: a Core Audio process tap of the system output, carried by a private
// aggregate device, read by an I/O procedure that only copies into the sink.
//
// Written from Apple's documentation of `AudioHardwareCreateProcessTap`, `CATapDescription` and
// aggregate devices, and the order of Apple's sample "Capturing system audio with Core Audio
// taps" and of the MIT-licensed AudioCap sample (insidegui): tap, aggregate device with the tap
// in its tap list, I/O procedure, start; teardown in reverse. The pitfalls (device change,
// stalls, the start timeout, teardown order) are the ones the `wm` engine's documents name.
//
// The aggregate device carries the tap and nothing else (review of 2026-11-28). Apple's sample
// and AudioCap also put the default output device into it as its main sub-device; an aggregate
// device carries every stream of its sub-devices, inputs included, so with an output device
// that has a microphone (AirPods, a USB or Bluetooth headset, a monitor with a microphone) the
// aggregate would open that microphone (and switch Bluetooth headphones to their call profile),
// and its first input buffers would be the microphone's, not the tap's. A tap-only aggregate
// runs on the tap's own clock, as the `wm` engine's capture does. The contract: "Never a
// microphone or any other input device." Three things hold that here:
//   - `aggregateDescription` names no sub-device and no main sub-device (tested);
//   - `open` reads the aggregate's active sub-devices back and refuses to start one that has any;
//   - the I/O procedure takes only the tap's own buffers, the last ones of the list (tested with
//     a list that has a foreign input buffer before the tap's).
//
// This path is never run on this machine by a test or a tool: it would make macOS ask the
// owner. It is run for the first time by his own agent.

/// What the I/O procedure is given: where the frames go, a scratch buffer made beforehand, how
/// many buffers of the list are the tap's, and a counter of its calls. It never allocates,
/// locks, logs or calls Objective-C.
final class IOContext: @unchecked Sendable {
    /// Frames a call converts at a time.
    static let chunkFrames = 2048
    unowned(unsafe) let sink: any PCMSink
    let scratch: UnsafeMutablePointer<Float>
    /// The tap's buffers: the last `tapBuffers` of the input list (1 for an interleaved tap, one
    /// per channel for a non-interleaved one). Worked out when the tap is made
    /// (`CoreAudioTap.tapBuffers(for:)`), never guessed from the list.
    let tapBuffers: Int
    let calls = Atomic<UInt64>(0)
    /// Set by the first sample that is not zero (looked for only until then).
    let heard = Atomic<Bool>(false)

    init(sink: any PCMSink, tapBuffers: Int = 1) {
        self.sink = sink
        self.tapBuffers = max(1, tapBuffers)
        scratch = UnsafeMutablePointer<Float>.allocate(capacity: Self.chunkFrames * 2)
        scratch.initialize(repeating: 0, count: Self.chunkFrames * 2)
    }

    deinit {
        scratch.deallocate()
    }

    /// One call of the I/O procedure. Only the tap's buffers are read: the last `tapBuffers` of
    /// the input list (whatever comes before them belongs to no tap and is never read; with the
    /// tap-only aggregate device there is nothing before them). They are float32, interleaved
    /// (one buffer of one or more channels) or not (one buffer per channel). Channel 0 is left,
    /// channel 1 right; one channel goes to both sides. A list that does not look like that is
    /// dropped.
    /// Hands interleaved stereo frames to the sink, and notes the first sample that is not zero
    /// (a bounded scan of this call's samples, only until one is found).
    @inline(__always)
    private func emit(_ pointer: UnsafePointer<Float>, count: Int) {
        if !heard.load(ordering: .relaxed) {
            for index in 0..<(count * 2) where pointer[index] != 0 {
                heard.store(true, ordering: .relaxed)
                break
            }
        }
        sink.write(pointer, count: count)
    }

    func deliver(_ list: UnsafePointer<AudioBufferList>) {
        calls.add(1, ordering: .relaxed)
        let all = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard all.count >= tapBuffers else { return }
        let first = all.count - tapBuffers
        if tapBuffers == 1 {
            let buffer = all[first]
            let channels = Int(buffer.mNumberChannels)
            guard channels >= 1, let data = buffer.mData else { return }
            let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            let samples = data.assumingMemoryBound(to: Float.self)
            if channels == 2 {
                emit(samples, count: frames)
                return
            }
            var done = 0
            while done < frames {
                let count = min(Self.chunkFrames, frames - done)
                for frame in 0..<count {
                    let base = (done + frame) * channels
                    let left = samples[base]
                    scratch[frame * 2] = left
                    scratch[frame * 2 + 1] = channels > 1 ? samples[base + 1] : left
                }
                emit(scratch, count: count)
                done += count
            }
            return
        }
        let leftBuffer = all[first], rightBuffer = all[first + 1]
        guard let leftData = leftBuffer.mData, let rightData = rightBuffer.mData else { return }
        let leftChannels = max(1, Int(leftBuffer.mNumberChannels)), rightChannels = max(1, Int(rightBuffer.mNumberChannels))
        let frames = min(Int(leftBuffer.mDataByteSize) / (MemoryLayout<Float>.size * leftChannels),
                         Int(rightBuffer.mDataByteSize) / (MemoryLayout<Float>.size * rightChannels))
        let left = leftData.assumingMemoryBound(to: Float.self), right = rightData.assumingMemoryBound(to: Float.self)
        var done = 0
        while done < frames {
            let count = min(Self.chunkFrames, frames - done)
            for frame in 0..<count {
                scratch[frame * 2] = left[(done + frame) * leftChannels]
                scratch[frame * 2 + 1] = right[(done + frame) * rightChannels]
            }
            emit(scratch, count: count)
            done += count
        }
    }
}

/// The I/O procedure. Its client data is the `IOContext`, held by the session until the
/// procedure is destroyed.
private func captureIOProc(_ device: AudioObjectID, _ now: UnsafePointer<AudioTimeStamp>, _ input: UnsafePointer<AudioBufferList>,
                           _ inputTime: UnsafePointer<AudioTimeStamp>, _ output: UnsafeMutablePointer<AudioBufferList>,
                           _ outputTime: UnsafePointer<AudioTimeStamp>, _ clientData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let clientData else { return noErr }
    Unmanaged<IOContext>.fromOpaque(clientData)._withUnsafeGuaranteedRef { $0.deliver(input) }
    return noErr
}

/// One running tap.
final class CoreAudioTapSession: TapSession {
    let tap: AudioObjectID
    let aggregate: AudioObjectID
    var ioProc: AudioDeviceIOProcID?
    let context: IOContext
    let format: PCMFormat
    var started = false

    init(tap: AudioObjectID, aggregate: AudioObjectID, context: IOContext, format: PCMFormat) {
        self.tap = tap
        self.aggregate = aggregate
        self.context = context
        self.format = format
    }

    var callbacks: UInt64 { context.calls.load(ordering: .relaxed) }
    var heardSound: Bool { context.heard.load(ordering: .relaxed) }
}

/// The real `TapBackend`.
@MainActor
public final class CoreAudioTap: TapBackend {
    private var listener: AudioObjectPropertyListenerBlock?
    /// Contexts whose I/O procedure could not be destroyed: Core Audio may still call them, so
    /// they are never freed.
    private var keptContexts: [IOContext] = []
    private let name: String

    public init(name: String = "Wallpaper Engine") {
        self.name = name
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    /// The audio object of a process, when it has one (a process that never used audio has none).
    private static func processObject(_ pid: Int32) -> AudioObjectID? {
        var address = Self.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var qualifier = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                UInt32(MemoryLayout<Int32>.size), &qualifier, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private static func defaultOutputDevice() -> AudioObjectID? {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    /// How many buffers of the I/O procedure's input list the tap fills: one for an interleaved
    /// format, one per channel for a non-interleaved one.
    static func tapBuffers(for format: AudioStreamBasicDescription) -> Int {
        format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? max(1, Int(format.mChannelsPerFrame)) : 1
    }

    /// The private aggregate device that carries the tap and nothing else: no sub-device, no
    /// main sub-device (so no stream of any real device, input or output, is part of it), the
    /// tap in its tap list, started with the tap, not stacked.
    static func aggregateDescription(name: String, uid: String, tapUUID: UUID) -> [String: Any] {
        [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: tapUUID.uuidString]],
        ]
    }

    /// How many real devices an aggregate device holds right now (its active sub-devices), or
    /// nil when Core Audio does not say.
    private static func activeSubDevices(of aggregate: AudioObjectID) -> Int? {
        var address = Self.address(kAudioAggregateDevicePropertyActiveSubDeviceList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(aggregate, &address, 0, nil, &size) == noErr else { return nil }
        return Int(size) / MemoryLayout<AudioObjectID>.size
    }

    public func open(sink: any PCMSink, excluding pids: [Int32]) throws -> any TapSession {
        var excluded: [AudioObjectID] = []
        for pid in [getpid()] + pids where pid > 0 {
            if let object = Self.processObject(pid), !excluded.contains(object) { excluded.append(object) }
        }

        // The tap: stereo, every process but the excluded ones, private, not muted.
        var tap = AudioObjectID(kAudioObjectUnknown)
        var tapUUID = UUID()
        var stereo = true
        func makeTap(stereo: Bool) -> OSStatus {
            let description = stereo ? CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
                : CATapDescription(monoGlobalTapButExcludeProcesses: excluded)
            description.name = name
            description.isPrivate = true
            description.muteBehavior = .unmuted
            tapUUID = description.uuid
            return AudioHardwareCreateProcessTap(description, &tap)
        }
        var status = makeTap(stereo: true)
        if status != noErr {
            stereo = false
            status = makeTap(stereo: false)
        }
        guard status == noErr else { throw TapError(.tapFailed, step: "AudioHardwareCreateProcessTap", status: status) }

        // Its format: float32 is what the I/O procedure reads.
        var formatAddress = Self.address(kAudioTapPropertyFormat)
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = AudioObjectGetPropertyData(tap, &formatAddress, 0, nil, &size, &description)
        guard status == noErr else {
            AudioHardwareDestroyProcessTap(tap)
            throw TapError(.tapFailed, step: "reading the tap's format", status: status)
        }
        guard description.mFormatID == kAudioFormatLinearPCM, description.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              description.mBitsPerChannel == 32, description.mSampleRate >= 8000, description.mChannelsPerFrame >= 1 else {
            AudioHardwareDestroyProcessTap(tap)
            throw TapError(.tapFailed, step: "the tap's format (not 32-bit float PCM: \(description.mFormatID) "
                + "\(description.mBitsPerChannel) bits at \(description.mSampleRate) Hz)", status: 0)
        }
        let format = PCMFormat(sampleRate: description.mSampleRate,
                               sourceChannels: stereo && description.mChannelsPerFrame >= 2 ? 2 : 1)

        // The private aggregate device that carries the tap and nothing else (no device of the
        // system, so never a microphone), on the tap's own clock.
        let aggregateDescription = Self.aggregateDescription(name: name, uid: "local.driftglass.audio.tap-\(getpid())-\(UUID().uuidString)",
                                                             tapUUID: tapUUID)
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &aggregate)
        guard status == noErr else {
            AudioHardwareDestroyProcessTap(tap)
            throw TapError(.aggregateFailed, step: "AudioHardwareCreateAggregateDevice", status: status)
        }
        // Checked, not assumed: an aggregate device that holds any real device is never started.
        let subDevices = Self.activeSubDevices(of: aggregate)
        guard subDevices == 0 else {
            AudioHardwareDestroyAggregateDevice(aggregate)
            AudioHardwareDestroyProcessTap(tap)
            throw TapError(.aggregateFailed, step: subDevices == nil
                ? "reading the aggregate device's sub-devices (it is not started without knowing that it holds no input device)"
                : "the aggregate device holds \(subDevices ?? 0) real device(s) besides the tap (it is never started with one)", status: 0)
        }

        // The I/O procedure, then the start.
        let context = IOContext(sink: sink, tapBuffers: Self.tapBuffers(for: description))
        let session = CoreAudioTapSession(tap: tap, aggregate: aggregate, context: context, format: format)
        sink.begin(format)
        var procID: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcID(aggregate, captureIOProc, Unmanaged.passUnretained(context).toOpaque(), &procID)
        guard status == noErr, let procID else {
            AudioHardwareDestroyAggregateDevice(aggregate)
            AudioHardwareDestroyProcessTap(tap)
            sink.end()
            throw TapError(.ioProcFailed, step: "AudioDeviceCreateIOProcID", status: status)
        }
        session.ioProc = procID
        status = AudioDeviceStart(aggregate, procID)
        guard status == noErr else {
            // A start that timed out may have begun without an answer: it is stopped before
            // anything is destroyed.
            session.started = true
            try? close(session)
            throw TapError(status == TapError.startTimeoutStatus ? .startTimeout : .startFailed, step: "AudioDeviceStart", status: status)
        }
        session.started = true
        return session
    }

    public func close(_ session: any TapSession) throws {
        guard let session = session as? CoreAudioTapSession else { return }
        var first: TapError?
        func note(_ step: String, _ status: OSStatus, _ code: HelperError = .teardownFailed) {
            if status != noErr, first == nil { first = TapError(code, step: step, status: status) }
        }
        if let procID = session.ioProc {
            if session.started { note("AudioDeviceStop", AudioDeviceStop(session.aggregate, procID)) }
            let destroyed = AudioDeviceDestroyIOProcID(session.aggregate, procID)
            note("AudioDeviceDestroyIOProcID", destroyed)
            if destroyed != noErr {
                // Core Audio may still call it: its context is never freed.
                keptContexts.append(session.context)
            }
            session.ioProc = nil
        }
        note("AudioHardwareDestroyAggregateDevice", AudioHardwareDestroyAggregateDevice(session.aggregate))
        note("AudioHardwareDestroyProcessTap", AudioHardwareDestroyProcessTap(session.tap))
        session.context.sink.end()
        if let first { throw first }
    }

    public func outputDeviceIsRunning() -> Bool {
        guard let device = Self.defaultOutputDevice() else { return false }
        var address = Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
    }

    public func watchOutputDevice(_ changed: @escaping @MainActor () -> Void) {
        unwatchOutputDevice()
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { changed() }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block) == noErr {
            listener = block
        }
    }

    public func unwatchOutputDevice() {
        guard let listener else { return }
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, listener)
        self.listener = nil
    }
}
