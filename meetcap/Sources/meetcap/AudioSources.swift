@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import os

/// A block of 16 kHz mono samples and the wall-clock time its last sample arrived.
struct AudioFrame: Sendable {
    let samples: [Float]
    let arrival: Date
    /// Only on live audio straight from a device.
    var time: CaptureTime?
}

let sampleRate = 16_000

/// Live microphone capture via AVAudioEngine, converted to 16 kHz mono Float32.
@MainActor
final class MicCapture {
    private var engine = AVAudioEngine()
    private var continuation: AsyncStream<AudioFrame>.Continuation?
    private var options: (channel: Int, meter: Bool, echoCancel: Bool) = (1, false, true)
    private var watchdog: Task<Void, Never>?
    private let lastBuffer = OSAllocatedUnfairLock(initialState: Date())
    private var configObserver: NSObjectProtocol?
    /// When the engine was last restarted in place, for the limit in `restartInPlace`.
    private var inPlaceRestarts: [Date] = []

    /// Returns nil when access is granted, else the reason it is not.
    nonisolated static func requestPermission() async -> String? {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return nil
        case .notDetermined:
            report("[setup] waiting for microphone access: answer the macOS dialog")
            return await AVCaptureDevice.requestAccess(for: .audio) ? nil : "denied at the prompt"
        case .restricted: return "restricted by policy"
        default: return "denied earlier"
        }
    }

    /// - Parameters:
    ///   - channel: 1-based input channel to transcribe. Multichannel interfaces put each input on its own
    ///     channel, and a generic downmix of them can come out silent, so one channel is picked explicitly.
    ///   - meter: print each channel's peak level once a second, to find the channel the mic is on.
    ///   - echoCancel: Apple voice processing on the input, which removes what the Mac plays through its output
    ///     (the call on speakers) from the mic signal. The processed voice is channel 1 of its output (which
    ///     reports 31 channels with the Babyface input and output devices), so `channel` is ignored.
    func start(channel: Int, meter: Bool, echoCancel: Bool) throws -> AsyncStream<AudioFrame> {
        options = (channel, meter, echoCancel)
        let (stream, continuation) = AsyncStream.makeStream(of: AudioFrame.self, bufferingPolicy: .unbounded)
        self.continuation = continuation
        try startEngine()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                self?.checkAlive()
            }
        }
        return stream
    }

    /// macOS stops the engine when the audio setup changes (the default input or output device switches, a headset is
    /// plugged in) and leaves restarting to the app. A live mic delivers buffers even in silence, so none for 1.5 s
    /// means it stopped. A new engine picks up the current devices and their formats.
    private func checkAlive() {
        let silentFor = Date().timeIntervalSince(lastBuffer.withLock { $0 })
        guard silentFor > 1.5 else {
            if recovering, silentFor >= 0 {
                recovering = false
                report("[mic: audio is back]")
            }
            return
        }
        if !recovering { report("[mic: no audio for \(String(format: "%.1f", silentFor)) s; restarting]") }
        recovering = true
        tearDown()
        engine = AVAudioEngine()
        do {
            try startEngine()
            // Closes an utterance cut off by the gap.
            continuation?.yield(AudioFrame(samples: [Float](repeating: 0, count: 3 * sampleRate), arrival: Date()))
        } catch {
            report("[mic: restart failed: \(error); trying again]")
            lastBuffer.withLock { $0 = Date() }
        }
    }

    private var recovering = false

    /// Stops the engine the way a device change does, to test the recovery.
    func simulateDeviceChange() {
        report("[mic: test: stopping the engine]")
        engine.stop()
    }

    private func tearDown() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// A new engine on the current devices, with voice processing when echo cancellation is on.
    private func startEngine() throws {
        if options.echoCancel {
            let input = engine.inputNode
            try input.setVoiceProcessingEnabled(true)
            // Keep the call and other apps at full volume; by default voice processing turns them down.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let engine = engine
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartInPlace(engine) }
        }
        try startTap()
    }

    /// Voice processing finishes setting up after it starts: with the built-in mic and a Babyface Pro as output, the
    /// input comes up as 15 or 17 channels and turns into 31 a few milliseconds later. AVAudioEngine reports that as a
    /// configuration change and stops. Rebuilding the engine then rebuilds voice processing, which reconfigures the mic
    /// and speakers and makes a running call app rebuild its audio; on a work laptop the new engine stopped the same way,
    /// every 4.5 s for the whole meeting, and the call was choppy. Starting the same engine again keeps voice processing
    /// and picks up the settled format. Past 5 in 30 s it is left to the watchdog, which builds a new engine.
    private func restartInPlace(_ changed: AVAudioEngine) {
        guard changed === engine, !engine.isRunning else { return }
        let now = Date()
        inPlaceRestarts = inPlaceRestarts.filter { now.timeIntervalSince($0) < 30 } + [now]
        guard inPlaceRestarts.count <= 5 else {
            if inPlaceRestarts.count == 6 { report("[mic: audio setup keeps changing; leaving it to the watchdog]") }
            return
        }
        report("[mic: audio setup changed; restarting the same engine]")
        engine.inputNode.removeTap(onBus: 0)
        do {
            try startTap()
        } catch {
            report("[mic: restart failed: \(error); the watchdog will try a new engine]")
        }
    }

    /// Installs the tap for the input's current format and starts the engine.
    private func startTap() throws {
        guard let continuation else { return }
        let (_, meter, echoCancel) = options
        let input = engine.inputNode
        let channel = echoCancel ? 1 : options.channel
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw MeetcapError("no microphone input available")
        }
        guard (1...Int(inFormat.channelCount)).contains(channel) else {
            throw MeetcapError("--channel \(channel) is out of range: the input has \(inFormat.channelCount) channels")
        }
        let device = AVCaptureDevice.default(for: .audio)?.localizedName ?? "unknown device"
        report("[mic: \(device), \(Int(inFormat.sampleRate)) Hz, \(inFormat.channelCount) ch, using channel \(channel)"
            + (echoCancel ? ", echo cancellation on]" : "]"))

        let resampler = try StreamResampler(inputRate: inFormat.sampleRate, channel: channel - 1, meter: meter, label: "mic")

        // ~100 ms buffers; the tap runs on an audio thread, so only convert and hand off here.
        let bufferSize = AVAudioFrameCount(inFormat.sampleRate / 10)
        input.installTap(
            onBus: 0, bufferSize: bufferSize, format: inFormat,
            block: Self.tapBlock(resampler: resampler, continuation: continuation, lastBuffer: lastBuffer))
        engine.prepare()
        try engine.start()
        // The first buffer can take a moment; allow 3 s before the watchdog steps in.
        lastBuffer.withLock { $0 = Date().addingTimeInterval(1.5) }
    }

    /// Built outside the main actor: the tap runs on an audio thread.
    private nonisolated static func tapBlock(
        resampler: StreamResampler, continuation: AsyncStream<AudioFrame>.Continuation,
        lastBuffer: OSAllocatedUnfairLock<Date>
    ) -> AVAudioNodeTapBlock {
        { buffer, when in
            lastBuffer.withLock { $0 = Date() }
            if let frame = resampler.frame(buffer, hostTime: when.hostTime) { continuation.yield(frame) }
        }
    }

    func stop() {
        watchdog?.cancel()
        tearDown()
        continuation?.finish()
    }
}

/// Takes one channel of the input (or the average of all channels when `channel` is nil) and resamples it to 16 kHz, keeping converter state across buffers so
/// there are no clicks at buffer edges. Used only from the single audio tap thread.
final class StreamResampler: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let monoFormat: AVAudioFormat
    private let outFormat: AVAudioFormat
    private let channel: Int?
    private let meter: Bool
    private let label: String
    private var peaks: [Float] = []
    private var meterFrames = 0
    /// Frames taken in and samples given out so far.
    private var framesIn = 0
    private var samplesOut = 0

    init(inputRate: Double, channel: Int?, meter: Bool, label: String) throws {
        monoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inputRate, channels: 1, interleaved: false)!
        outFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: monoFormat, to: outFormat) else {
            throw MeetcapError("cannot resample \(Int(inputRate)) Hz to 16 kHz")
        }
        self.converter = converter
        self.channel = channel
        self.meter = meter
        self.label = label
    }

    /// The buffer resampled, with the time of its first sample; nil when the converter gave nothing.
    func frame(_ buffer: AVAudioPCMBuffer, hostTime: UInt64) -> AudioFrame? {
        // Output runs a little ahead of or behind the input at buffer edges.
        let ahead = Double(samplesOut) / outFormat.sampleRate - Double(framesIn) / monoFormat.sampleRate
        let time = CaptureTime(position: samplesOut, seconds: AVAudioTime.seconds(forHostTime: hostTime) + ahead)
        let samples = convert(buffer)
        framesIn += Int(buffer.frameLength)
        samplesOut += samples.count
        return samples.isEmpty ? nil : AudioFrame(samples: samples, arrival: Date(), time: time)
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let channels = Int(buffer.format.channelCount)
        guard let data = buffer.floatChannelData, channels > (channel ?? 0) else { return [] }
        let frames = Int(buffer.frameLength)
        let interleaved = buffer.format.isInterleaved
        let sample = { (c: Int, i: Int) in interleaved ? data[0][i * channels + c] : data[c][i] }
        if meter { measure(sample, channels: channels, frames: frames, rate: buffer.format.sampleRate) }

        guard let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength) else { return [] }
        mono.frameLength = buffer.frameLength
        // Non-interleaved float input gives one pointer per channel; interleaved gives one strided pointer.
        let out0 = mono.floatChannelData![0]
        if let channel {
            if interleaved { for i in 0..<frames { out0[i] = sample(channel, i) } }
            else { out0.update(from: data[channel], count: frames) }
        } else {
            let scale = 1 / Float(channels)
            for i in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += sample(c, i) }
                out0[i] = sum * scale
            }
        }

        let capacity = AVAudioFrameCount(Double(frames) * outFormat.sampleRate / monoFormat.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return [] }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return mono
        }
        guard status != .error, let outData = out.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: outData[0], count: Int(out.frameLength)))
    }

    private func measure(_ sample: (Int, Int) -> Float, channels: Int, frames: Int, rate: Double) {
        if peaks.count != channels { peaks = [Float](repeating: 0, count: channels) }
        for c in 0..<channels {
            for i in 0..<frames { peaks[c] = max(peaks[c], abs(sample(c, i))) }
        }
        meterFrames += frames
        guard Double(meterFrames) >= rate else { return }
        let levels = peaks.enumerated().map { "\($0.offset + 1):\(Int((20 * log10(max(Double($0.element), 1e-9))).rounded()))" }
        report("  [\(label) channel peaks dBFS " + levels.joined(separator: " ") + "]")
        peaks = [Float](repeating: 0, count: channels)
        meterFrames = 0
    }
}

/// Plays an audio file into the pipeline at real-time pace, for repeatable tests and latency checks.
func fileFrames(_ url: URL, trailingSilence: Double = 3.0) throws -> AsyncStream<AudioFrame> {
    var samples = try AudioConverter().resampleAudioFile(url)
    samples += [Float](repeating: 0, count: Int(trailingSilence * Double(sampleRate)))
    let all = samples
    let frameSize = sampleRate / 10
    return AsyncStream { continuation in
        let task = Task {
            let clock = ContinuousClock()
            var deadline = clock.now
            var offset = 0
            while offset < all.count, !Task.isCancelled {
                deadline += .milliseconds(100)
                try? await clock.sleep(until: deadline)
                let end = min(offset + frameSize, all.count)
                continuation.yield(AudioFrame(samples: Array(all[offset..<end]), arrival: Date()))
                offset = end
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}

struct MeetcapError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
