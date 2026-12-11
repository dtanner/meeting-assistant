// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "meetcap",
    platforms: [.macOS("14.4")],
    dependencies: [
        // ASR/VAD + diarization only; drops TTS and the NeMo text-normalization engine.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.6", traits: ["Diarizer"]),
    ],
    targets: [
        .executableTarget(
            name: "meetcap",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]
        ),
    ]
)
