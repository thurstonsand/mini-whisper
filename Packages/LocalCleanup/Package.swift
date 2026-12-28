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
      url: "https://github.com/ggml-org/llama.cpp/releases/download/b13710/llama-b13710-xcframework.zip",
      checksum: "c76bbe9e3cef358e4f3fe6bebd475e4cd03c95dc05ce8fdf91049d41fbaf50b0",
    ),
    .target(name: "LocalCleanup", dependencies: ["llama", "ModelLibrary"]),
    .testTarget(name: "LocalCleanupTests", dependencies: ["LocalCleanup", "ModelLibrary"]),
  ],
)
