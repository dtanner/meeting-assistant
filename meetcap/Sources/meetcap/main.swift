import FluidAudio
import Foundation

let usage = """
    usage:
      meetcap transcribe <audio-file> [--model v2|v3|ultra]
      meetcap listen [--out transcript.txt] [--speaker Dan] [--input <audio-file>]
                     [--final tdt|eou] [--model v2|v3|ultra] [--eou-debounce <ms>] [--channel <n>] [--meter] [--pid-file <path>] [--verbose]

    listen captures the microphone (or plays --input at real-time pace) and appends
    one "[HH:MM:SS] <speaker>: text" line per utterance to the --out file. Ctrl-C or SIGTERM stops
    and writes the line in progress. --pid-file holds the process id while listening.
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func parseModel(_ name: String) -> AsrModelVersion {
    switch name {
    case "v2": return .v2
    case "v3": return .v3
    case "ultra": return .ultra
    default: fail("unknown model '\(name)'\n\(usage)")
    }
}

/// Returns the value after `flag`, if present.
func option(_ flag: String, in args: [String]) -> String? {
    guard let i = args.firstIndex(of: flag) else { return nil }
    guard i + 1 < args.count else { fail("\(flag) needs a value\n\(usage)") }
    return args[i + 1]
}

func transcribe(path: String, version: AsrModelVersion) async throws {
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: url.path) else { fail("no such file: \(path)") }

    let loadStart = Date()
    let models = try await AsrModels.downloadAndLoad(version: version)
    let asr = AsrManager(config: .default)
    try await asr.loadModels(models)
    let loadSeconds = Date().timeIntervalSince(loadStart)

    let samples = try AudioConverter().resampleAudioFile(url)
    var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
    let start = Date()
    let result = try await asr.transcribe(samples, decoderState: &state)
    let seconds = Date().timeIntervalSince(start)

    print(result.text)
    let audioSeconds = Double(samples.count) / 16_000
    report(String(
        format: "[model load %.1fs, audio %.1fs, transcribe %.2fs, RTFx %.0f]",
        loadSeconds, audioSeconds, seconds, audioSeconds / max(seconds, 0.001)
    ))
}

@MainActor
func listen(_ options: ListenOptions, input: URL?, pidFile: URL?) async throws {
    let loadStart = Date()
    let vad = try await VadManager()
    let eou = StreamingEouAsrManager(chunkSize: .ms160, eouDebounceMs: options.eouDebounceMs)
    try await eou.loadModels()
    var asr: AsrManager?
    if options.finalText == .tdt {
        let manager = AsrManager(config: .default)
        try await manager.loadModels(try await AsrModels.downloadAndLoad(version: options.model))
        asr = manager
    }
    let listener = try await Listener(options: options, vad: vad, eou: eou, asr: asr)
    report(String(format: "[models ready in %.1fs]", Date().timeIntervalSince(loadStart)))

    let frames: AsyncStream<AudioFrame>
    var mic: MicCapture?
    if let input {
        frames = try fileFrames(input)
    } else {
        if let reason = await MicCapture.requestPermission() {
            fail("microphone access \(reason): allow your terminal app in System Settings > Privacy & Security > Microphone, then restart it")
        }
        let capture = MicCapture()
        frames = try capture.start(channel: options.channel, meter: options.meter)
        mic = capture
    }
    report("[listening → \(options.output.path); Ctrl-C to stop]")
    if let pidFile { try "\(getpid())\n".write(to: pidFile, atomically: true, encoding: .utf8) }
    defer { if let pidFile { try? FileManager.default.removeItem(at: pidFile) } }

    // Ctrl-C / SIGTERM end the stream; the open utterance is flushed below.
    var signalSources: [DispatchSourceSignal] = []
    let frameTask = Task {
        for await frame in frames {
            try await listener.consume(frame)
        }
    }
    for sig in [SIGINT, SIGTERM] {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                if let mic { mic.stop() } else { frameTask.cancel() }
            }
        }
        source.resume()
        signalSources.append(source)
    }

    do {
        try await frameTask.value
    } catch is CancellationError {}
    try await listener.flush()

    let latencies = await listener.latencies.sorted()
    if !latencies.isEmpty {
        let pick = { (q: Double) in latencies[min(latencies.count - 1, Int(Double(latencies.count) * q))] }
        report(String(
            format: "[%d lines; end-of-speech → line latency: median %.2fs, p90 %.2fs, max %.2fs]",
            latencies.count, pick(0.5), pick(0.9), latencies.last!
        ))
    }
    signalSources.forEach { $0.cancel() }
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usage) }
args.removeFirst()
let verbose = args.contains("--verbose")
AppLogger.minimumLevel = verbose ? .info : .warning

do {
    switch command {
    case "transcribe":
        guard let path = args.first, !path.hasPrefix("--") else { fail(usage) }
        try await transcribe(path: path, version: option("--model", in: args).map(parseModel) ?? .v3)
    case "listen":
        var options = ListenOptions()
        if let out = option("--out", in: args) { options.output = URL(fileURLWithPath: out) }
        if let speaker = option("--speaker", in: args) { options.speaker = speaker }
        if let model = option("--model", in: args) { options.model = parseModel(model) }
        if let final = option("--final", in: args) {
            guard let value = FinalText(rawValue: final) else { fail("unknown --final '\(final)'\n\(usage)") }
            options.finalText = value
        }
        if let ms = option("--eou-debounce", in: args) {
            guard let value = Int(ms), value >= 0 else { fail("bad --eou-debounce '\(ms)'") }
            options.eouDebounceMs = value
        }
        options.meter = args.contains("--meter")
        if let channel = option("--channel", in: args) {
            guard let value = Int(channel), value >= 1 else { fail("bad --channel '\(channel)'") }
            options.channel = value
        }
        let input = option("--input", in: args).map { URL(fileURLWithPath: $0) }
        if let input, !FileManager.default.fileExists(atPath: input.path) { fail("no such file: \(input.path)") }
        let pidFile = option("--pid-file", in: args).map { URL(fileURLWithPath: $0) }
        try await listen(options, input: input, pidFile: pidFile)
    default:
        fail(usage)
    }
} catch {
    fail("error: \(error)")
}
