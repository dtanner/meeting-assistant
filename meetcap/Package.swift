// swift-tools-version: 6.2
import Foundation
import PackageDescription

// Embedded so macOS shows a microphone prompt with a reason string for the CLI binary.
let infoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Support/Info.plist").path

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
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", infoPlist]),
            ]
        ),
        .testTarget(name: "meetcapTests", dependencies: ["meetcap"]),
    ]
)
