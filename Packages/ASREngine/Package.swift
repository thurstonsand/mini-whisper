// swift-tools-version: 6.2

import PackageDescription

let package = Package(
  name: "ASREngine", platforms: [.macOS(.v26)],
  products: [
    .library(name: "ASREngine", targets: ["ASREngine"]),
    .executable(name: "asr-replay", targets: ["ASRReplay"]),
  ],
  dependencies: [
    .package(path: "../ModelLibrary"),
    .package(
      url: "https://github.com/FluidInference/FluidAudio.git",
      exact: "0.18.5",
      traits: [],
    ),
  ],
  targets: [
    // transcribe.cpp's release xcframework, pinned by release tag and checksum.
    .binaryTarget(
      name: "CTranscribe",
      url: "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0/TranscribeCpp.xcframework.zip",
      checksum: "f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd",
    ),
    .target(
      name: "ASREngine",
      dependencies: [
        "CTranscribe", .product(name: "FluidAudio", package: "FluidAudio"), "ModelLibrary",
      ],
    ),
    .executableTarget(name: "ASRReplay", dependencies: ["ASREngine", "ModelLibrary"]),
    .testTarget(name: "ASREngineTests", dependencies: ["ASREngine", "ModelLibrary"]),
  ],
)
