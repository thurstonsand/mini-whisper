// swift-tools-version: 6.2

import PackageDescription

let package = Package(
  name: "LocalCleanup", platforms: [.macOS(.v26)],
  products: [.library(name: "LocalCleanup", targets: ["LocalCleanup"])],
  dependencies: [.package(path: "../ModelLibrary")],
  targets: [
    // llama.cpp's own release artifact, pinned by build number and checksum: the runtime is
    // whatever these bytes are, and nothing resolves to a newer one behind our back.
    .binaryTarget(
      name: "llama",
      url: "https://github.com/ggml-org/llama.cpp/releases/download/b13435/llama-b13435-xcframework.zip",
      checksum: "40214ecb637b019a29fb546d20417989f5a239b3fdfdb4c670238024acffdcd0",
    ),
    .target(name: "LocalCleanup", dependencies: ["llama", "ModelLibrary"]),
    .testTarget(name: "LocalCleanupTests", dependencies: ["LocalCleanup", "ModelLibrary"]),
  ],
)
