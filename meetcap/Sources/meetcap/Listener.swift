@preconcurrency import AVFoundation
import FluidAudio
import Foundation

/// Where the final text of an utterance comes from.
enum FinalText: String {
    /// Re-transcribe the utterance audio with Parakeet TDT (more accurate, ~tens of ms per utterance).
    case tdt
    /// Use the streaming EOU model's own transcript.
    case eou
}

struct ListenOptions {
    var speaker = "Dan"
    var output = URL(fileURLWithPath: "transcript.txt")
    var finalText = FinalText.tdt
    var model = AsrModelVersion.v3
    var eouDebounceMs = 1280
    var vadThreshold: Float = 0.5
    /// End the utterance after this much VAD silence even if the EOU model never confirms.
    var fallbackSilence = 2.0
    var maxUtterance = 30.0
    var preroll = 0.5
    /// Print audio level and VAD probability once a second.
    var meter = false
    /// 1-based input channel of the mic (multichannel audio interfaces).
    var channel = 1
}

/// Why an utterance ended.
enum EndReason: String {
    case eou, silence, max, stop
}

/// Segments a 16 kHz stream into utterances and writes one transcript line per utterance.
///
/// Silero VAD (256 ms chunks) opens an utterance. Audio is then fed to the streaming Parakeet EOU model until it
/// confirms end-of-utterance (or a VAD-silence / max-length fallback), and the utterance audio is transcribed.
actor Listener {
    private let options: ListenOptions
    private let vad: VadManager
    private let eou: StreamingEouAsrManager
    private let asr: AsrManager?
    private let sink: TranscriptSink
    private let source: LineSource

    private var vadState: VadStreamState
    private var vadPending: [Float] = []
    private var preroll: [Float] = []

    private var utterance: [Float]?
    private var utteranceStart = Date()
    private var lastVoicedArrival = Date()
    private var silentSamples = 0

    private(set) var latencies: [Double] = []
    var speaker: String { options.speaker }

    private var meterSamples = 0
    private var meterSquares: Double = 0
    private var meterPeak: Float = 0
    private var meterMaxProb: Float = 0

    init(
        options: ListenOptions, source: LineSource, vad: VadManager, eou: StreamingEouAsrManager, asr: AsrManager?,
        sink: TranscriptSink
    ) async throws {
        self.options = options
        self.vad = vad
        self.eou = eou
        self.asr = asr
        self.sink = sink
        self.source = source
        self.vadState = await vad.makeStreamState()
    }

    func consume(_ frame: AudioFrame) async throws {
        vadPending.append(contentsOf: frame.samples)
        while vadPending.count >= VadManager.chunkSize {
            let chunk = Array(vadPending.prefix(VadManager.chunkSize))
            vadPending.removeFirst(VadManager.chunkSize)
            try await handle(chunk, arrival: frame.arrival)
        }
    }

    /// Ends any open utterance (Ctrl-C / SIGTERM / end of file).
    func flush() async throws {
        if !vadPending.isEmpty, utterance != nil {
            utterance?.append(contentsOf: vadPending)
            try await feedEou(vadPending)
        }
        vadPending.removeAll()
        if utterance != nil { try await endUtterance(.stop) }
    }

    private func handle(_ chunk: [Float], arrival: Date) async throws {
        let result = try await vad.processStreamingChunk(chunk, state: vadState, config: .default)
        vadState = result.state
        let voiced = result.probability >= options.vadThreshold
        if voiced, source == .call { await sink.callVoiced(at: arrival) }
        if options.meter { meter(chunk, probability: result.probability) }

        guard utterance != nil else {
            guard voiced else {
                preroll.append(contentsOf: chunk)
                let keep = Int(options.preroll * Double(sampleRate))
                if preroll.count > keep { preroll.removeFirst(preroll.count - keep) }
                return
            }
            let opening = preroll + chunk
            preroll.removeAll()
            utterance = opening
            utteranceStart = arrival.addingTimeInterval(-Double(opening.count) / Double(sampleRate))
            lastVoicedArrival = arrival
            silentSamples = 0
            try await feedEou(opening)
            return
        }

        utterance?.append(contentsOf: chunk)
        try await feedEou(chunk)
        if voiced {
            lastVoicedArrival = arrival
            silentSamples = 0
        } else {
            silentSamples += chunk.count
        }

        if await eou.eouDetected {
            try await endUtterance(.eou)
        } else if Double(silentSamples) >= options.fallbackSilence * Double(sampleRate) {
            try await endUtterance(.silence)
        } else if Double(utterance?.count ?? 0) >= options.maxUtterance * Double(sampleRate) {
            try await endUtterance(.max)
        }
    }

    private func meter(_ chunk: [Float], probability: Float) {
        for x in chunk {
            meterSquares += Double(x * x)
            meterPeak = max(meterPeak, abs(x))
        }
        meterSamples += chunk.count
        meterMaxProb = max(meterMaxProb, probability)
        guard meterSamples >= sampleRate else { return }
        let rms = (meterSquares / Double(meterSamples)).squareRoot()
        report(String(
            format: "  [%@ meter rms %.1f dBFS, peak %.1f dBFS, max vad %.2f%@]",
            options.speaker, 20 * log10(max(rms, 1e-9)), 20 * log10(Double(max(meterPeak, 1e-9))), meterMaxProb,
            utterance == nil ? "" : ", in utterance"))
        meterSamples = 0
        meterSquares = 0
        meterPeak = 0
        meterMaxProb = 0
    }

    private func feedEou(_ samples: [Float]) async throws {
        let buffer = try makeBuffer(samples)
        _ = try await eou.process(audioBuffer: buffer)
    }

    private func endUtterance(_ reason: EndReason) async throws {
        guard var samples = utterance else { return }
        utterance = nil
        let eouText = try await eou.finish()
        await eou.reset()

        let asrStart = Date()
        var text = eouText
        if options.finalText == .tdt, let asr {
            // TDT needs at least 1 s of audio.
            if samples.count < sampleRate { samples += [Float](repeating: 0, count: sampleRate - samples.count) }
            var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
            text = try await asr.transcribe(samples, decoderState: &state).text
        }
        let asrSeconds = Date().timeIntervalSince(asrStart)

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            report(String(
                format: "  (%@: dropped empty %.1fs utterance, end=%@)", options.speaker, Double(samples.count) / 16_000,
                reason.rawValue))
            return
        }
        try await sink.line(source: source, start: utteranceStart, end: lastVoicedArrival, speaker: options.speaker, text: text)
        let latency = Date().timeIntervalSince(lastVoicedArrival)
        if reason != .stop { latencies.append(latency) }
        report(String(format: "  (%@ latency %.2fs, end=%@, asr %.0fms)", options.speaker, latency, reason.rawValue, asrSeconds * 1000))
    }
}

private func makeBuffer(_ samples: [Float]) throws -> AVAudioPCMBuffer {
    let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false)!
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
        throw MeetcapError("cannot allocate audio buffer")
    }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { src in
        buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
    }
    return buffer
}

/// Appends `[HH:MM:SS] Speaker: text` lines; each write goes straight to the file. Shared by the mic and call
/// pipelines, so writes are serialized.
final class TranscriptWriter: @unchecked Sendable {
    private let handle: FileHandle
    private let formatter: DateFormatter
    private let lock = NSLock()

    init(url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
    }

    func write(time: Date, speaker: String, text: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let line = "[\(formatter.string(from: time))] \(speaker): \(text)\n"
        try handle.write(contentsOf: Data(line.utf8))
        FileHandle.standardOutput.write(Data(line.utf8))
    }

    deinit { try? handle.close() }
}

func report(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}
