@preconcurrency import AVFoundation
import AppKit
import CoreAudio
import Darwin
import Foundation
import os

/// Call audio from Teams/Slack via a Core Audio process tap (macOS 14.4+), converted to 16 kHz mono.
///
/// The tap is a stereo mixdown of every audio process whose bundle ID starts with one of `apps` (so helper
/// processes such as `com.tinyspeck.slackmacgap.helper` are included) or whose executable name equals one.
/// When Core Audio reports a change to its process list or default output device (and every 5 s as a backstop),
/// the matching set is checked and the tap rebuilt if it changed, so an app that starts, quits or opens a new
/// audio helper mid-run is picked up. With no matching process, no frames flow and the pipeline waits.
final class CallCapture: @unchecked Sendable {
    private let apps: [String]
    private let meter: Bool
    private let queue = DispatchQueue(label: "meetcap.call")
    /// IO callbacks run here, apart from `queue`, so stopping the device from `queue` cannot deadlock.
    private let ioQueue = DispatchQueue(label: "meetcap.call.io", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var listener: AudioObjectPropertyListenerBlock?
    private var continuation: AsyncStream<AudioFrame>.Continuation?

    // Accessed only on `queue`.
    private var signature: Signature?
    private var tap: ActiveTap?
    private var warnedSilence = false

    struct Signature: Equatable {
        var processes: [AudioObjectID]
        var outputUID: String
    }

    struct TappedProcess {
        let object: AudioObjectID
        let pid: pid_t
        let name: String
    }

    init(apps: [String], meter: Bool) {
        self.apps = apps
        self.meter = meter
    }

    func start() -> AsyncStream<AudioFrame> {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioFrame.self, bufferingPolicy: .unbounded)
        self.continuation = continuation
        report("[call: watching for \(apps.joined(separator: ", "))]")
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(5))
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.resume()
        self.timer = timer
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice] {
            var addr = address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue, listener)
        }
        self.listener = listener
        return stream
    }

    func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            if let listener {
                for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice] {
                    var addr = address(selector)
                    AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue, listener)
                }
                self.listener = nil
            }
            tap?.close()
            tap = nil
            continuation?.finish()
        }
    }

    private func refresh() {
        let matched = matchingProcesses(apps: apps)
        let next = Signature(processes: matched.map(\.object).sorted(), outputUID: (try? defaultOutputUID()) ?? "")
        if let tap { checkSilence(tap.stats(), matched) }
        guard next != signature else { return }
        signature = next

        if tap != nil {
            tap?.close()
            tap = nil
            // Closes an utterance cut off by the detach instead of leaving it open until audio returns.
            continuation?.yield(AudioFrame(samples: [Float](repeating: 0, count: 3 * sampleRate), arrival: Date()))
        }
        guard !matched.isEmpty else {
            report("[call: no matching audio process; waiting]")
            return
        }
        let names = matched.map { "\($0.name) (\($0.pid))" }.joined(separator: ", ")
        do {
            tap = try ActiveTap(processes: matched.map(\.object), meter: meter, queue: ioQueue) {
                [continuation] frame in continuation?.yield(frame)
            }
            report("[call: tapping \(names)]")
        } catch {
            report("[call: tap failed for \(names): \(error); retrying on next change]")
        }
    }

    /// Without the system-audio permission a tap delivers exact zeros and no error, so warn when a tapped
    /// process says it is playing but nothing comes through.
    private func checkSilence(_ stats: (callbacks: Int, frames: Int, peak: Float), _ processes: [TappedProcess]) {
        if meter { report("  [call tap: \(stats.callbacks) buffers, \(stats.frames) frames]") }
        let playing = processes.contains {
            ((try? read($0.object, kAudioProcessPropertyIsRunningOutput, UInt32.self)) ?? 0) != 0
        }
        guard playing, stats.frames > 0, stats.peak == 0 else { return }
        if !warnedSilence {
            report("[call: tapped app is playing but the tap hears exact silence; allow Otto in System Settings > "
                + "Privacy & Security > Screen & System Audio Recording (System Audio Recording Only)]")
        }
        warnedSilence = true
    }
}

/// The audio processes of the call apps, helpers included.
private func matchingProcesses(apps: [String]) -> [CallCapture.TappedProcess] {
    guard let objects = try? readArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList, AudioObjectID.self)
    else { return [] }
    return objects.compactMap { object in
        let bundleID = (try? readString(object, kAudioProcessPropertyBundleID)) ?? ""
        let pid = (try? read(object, kAudioProcessPropertyPID, pid_t.self)) ?? -1
        let name = executableName(pid)
        let match = apps.contains { app in
            (!bundleID.isEmpty && (bundleID == app || bundleID.hasPrefix(app + "."))) || name == app
        }
        return match ? CallCapture.TappedProcess(object: object, pid: pid, name: bundleID.isEmpty ? name : bundleID) : nil
    }
}

/// Whether a call app is using a microphone now, which Teams and Slack do during a call.
func isRecording(apps: [String]) -> Bool {
    !appsRecording(apps: apps).isEmpty
}

/// The entries of `apps` with a process using a microphone now, by display name ("Microsoft Teams"), in `apps` order.
func appsRecording(apps: [String]) -> [String] {
    let recording = matchingProcesses(apps: apps).filter {
        ((try? read($0.object, kAudioProcessPropertyIsRunningInput, UInt32.self)) ?? 0) != 0
    }
    let named = apps.filter { app in
        recording.contains { $0.name == app || $0.name.hasPrefix(app + ".") }
    }.map { app in
        NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.localizedName ?? app
    }
    // A process matched by executable name but listed by its bundle ID.
    return named.isEmpty ? recording.map(\.name) : named
}

/// One process tap plus the private aggregate device that delivers its audio.
private final class ActiveTap {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    /// IO callbacks and frames since the last `stats()`.
    private let counters = OSAllocatedUnfairLock(initialState: (callbacks: 0, frames: 0, peak: Float(0)))

    /// Buffers, frames and peak level since the last call.
    func stats() -> (callbacks: Int, frames: Int, peak: Float) {
        counters.withLock { state in
            defer { state = (0, 0, 0) }
            return state
        }
    }

    init(
        processes: [AudioObjectID], meter: Bool, queue: DispatchQueue,
        deliver: @escaping @Sendable (AudioFrame) -> Void
    ) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "meetcap call tap"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tapID), "create process tap")

        do {
            // Tap-only: no sub-device, so the aggregate runs on the tap's clock and opens no hardware input.
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "meetcap call",
                kAudioAggregateDeviceUIDKey: "meetcap-call-" + UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [
                    [kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString],
                ],
            ]
            try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &deviceID), "create aggregate device")

            var asbd = try read(tapID, kAudioTapPropertyFormat, AudioStreamBasicDescription.self)
            guard let format = AVAudioFormat(streamDescription: &asbd) else {
                throw MeetcapError("unsupported tap format \(asbd)")
            }
            report("[call: tap format \(Int(format.sampleRate)) Hz, \(format.channelCount) ch]")
            guard format.isInterleaved, format.commonFormat == .pcmFormatFloat32 else {
                throw MeetcapError("expected interleaved float from the tap, got \(format)")
            }
            let resampler = try StreamResampler(inputRate: format.sampleRate, channel: nil, meter: meter, label: "call")

            try check(AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, queue) { [unowned self] _, inputData, _, _, _ in
                // Taps deliver interleaved float. Were a sub-device added, its input streams would come first, so the
                // tap's stream is taken as the last buffer.
                let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
                guard let last = list.last, last.mNumberChannels == format.channelCount else { return }
                var single = AudioBufferList(mNumberBuffers: 1, mBuffers: last)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: &single, deallocator: nil)
                else { return }
                let data = buffer.floatChannelData![0]
                let count = Int(buffer.frameLength) * Int(format.channelCount)
                let peak = UnsafeBufferPointer(start: data, count: count).reduce(Float(0)) { max($0, abs($1)) }
                counters.withLock {
                    $0.callbacks += 1
                    $0.frames += Int(buffer.frameLength)
                    $0.peak = max($0.peak, peak)
                }
                let samples = resampler.convert(buffer)
                if !samples.isEmpty { deliver(AudioFrame(samples: samples, arrival: Date())) }
            }, "create IO proc")
            try check(AudioDeviceStart(deviceID, procID), "start aggregate device")
        } catch {
            close()
            throw error
        }
    }

    func close() {
        if deviceID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(deviceID, procID)
                AudioDeviceDestroyIOProcID(deviceID, procID)
            }
            AudioHardwareDestroyAggregateDevice(deviceID)
            deviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        procID = nil
    }
}

/// Every process Core Audio knows as an audio client: object, pid, bundle ID, executable, and whether it is
/// playing or recording now. For finding the bundle IDs of a call app and its helpers.
func listAudioProcesses() throws -> [String] {
    let objects = try readArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList, AudioObjectID.self)
    return objects.map { object in
        let bundleID = (try? readString(object, kAudioProcessPropertyBundleID)) ?? ""
        let pid = (try? read(object, kAudioProcessPropertyPID, pid_t.self)) ?? -1
        let output = ((try? read(object, kAudioProcessPropertyIsRunningOutput, UInt32.self)) ?? 0) != 0
        let input = ((try? read(object, kAudioProcessPropertyIsRunningInput, UInt32.self)) ?? 0) != 0
        let state = [output ? "playing" : nil, input ? "recording" : nil].compactMap { $0 }.joined(separator: ",")
        return "\(pid)\t\(bundleID.isEmpty ? "-" : bundleID)\t\(executableName(pid))\t\(state)"
    }
}

// MARK: - Core Audio property helpers

private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}

private func check(_ status: OSStatus, _ what: String) throws {
    guard status == noErr else { throw MeetcapError("\(what) failed (OSStatus \(status))") }
}

private func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _: T.Type) throws -> T {
    var addr = address(selector)
    var size = UInt32(MemoryLayout<T>.size)
    let value = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
    defer { value.deallocate() }
    try check(AudioObjectGetPropertyData(object, &addr, 0, nil, &size, value), "read property \(selector)")
    return value.load(as: T.self)
}

private func readArray<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _: T.Type) throws -> [T] {
    var addr = address(selector)
    var size: UInt32 = 0
    try check(AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size), "size of property \(selector)")
    let count = Int(size) / MemoryLayout<T>.stride
    guard count > 0 else { return [] }
    let values = UnsafeMutablePointer<T>.allocate(capacity: count)
    defer { values.deallocate() }
    try check(AudioObjectGetPropertyData(object, &addr, 0, nil, &size, values), "read property \(selector)")
    return Array(UnsafeBufferPointer(start: values, count: Int(size) / MemoryLayout<T>.stride))
}

private func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
    var addr = address(selector)
    var size = UInt32(MemoryLayout<CFString?>.size)
    var value: Unmanaged<CFString>?
    try check(AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value), "read property \(selector)")
    return value?.takeRetainedValue() as String? ?? ""
}

private func defaultOutputUID() throws -> String {
    let device = try read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID.self)
    return try readString(device, kAudioDevicePropertyDeviceUID)
}

private func executableName(_ pid: pid_t) -> String {
    guard pid > 0 else { return "" }
    var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
    let length = proc_pidpath(pid, &path, UInt32(path.count))
    guard length > 0 else { return "" }
    return URL(fileURLWithPath: String(decoding: path.prefix(Int(length)), as: UTF8.self)).lastPathComponent
}
