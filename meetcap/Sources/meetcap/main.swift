import FluidAudio
import Foundation

let usage = """
    usage: meetcap transcribe <audio-file> [--model v2|v3|ultra]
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
    FileHandle.standardError.write(Data(String(
        format: "[model load %.1fs, audio %.1fs, transcribe %.2fs, RTFx %.0f]\n",
        loadSeconds, audioSeconds, seconds, audioSeconds / max(seconds, 0.001)
    ).utf8))
}

var args = Array(CommandLine.arguments.dropFirst())
guard args.first == "transcribe", args.count >= 2 else { fail(usage) }
args.removeFirst()
let path = args.removeFirst()
var version: AsrModelVersion = .v3
if let i = args.firstIndex(of: "--model"), i + 1 < args.count { version = parseModel(args[i + 1]) }

do {
    try await transcribe(path: path, version: version)
} catch {
    fail("error: \(error)")
}
