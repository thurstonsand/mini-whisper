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
      url: "https://github.com/ggml-org/llama.cpp/releases/download/b12977/llama-b12977-xcframework.zip",
      checksum: "d67f2446d7ba353cd7145f4fc5ff36f1b92698334ee1fefed81de4bacfbad322",
    ),
    .target(name: "LocalCleanup", dependencies: ["llama", "ModelLibrary"]),
    .testTarget(name: "LocalCleanupTests", dependencies: ["LocalCleanup", "ModelLibrary"]),
  ],
)
