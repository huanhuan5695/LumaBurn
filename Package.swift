// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LumaBurn",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CDSupport"),
        .executableTarget(name: "LumaBurn", dependencies: ["CDSupport"]),
        .testTarget(name: "LumaBurnTests", dependencies: ["LumaBurn"])
    ]
)
