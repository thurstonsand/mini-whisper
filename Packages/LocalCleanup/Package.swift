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
      url: "https://github.com/ggml-org/llama.cpp/releases/download/b13171/llama-b13171-xcframework.zip",
      checksum: "63ce4af225bd12da9bfde5afe81bcb4e98c9e18a7d8ca6781e8dbc978870a271",
    ),
    .target(name: "LocalCleanup", dependencies: ["llama", "ModelLibrary"]),
    .testTarget(name: "LocalCleanupTests", dependencies: ["LocalCleanup", "ModelLibrary"]),
  ],
)
