// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Afterglow",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "AfterglowCore"),
        .executableTarget(name: "Afterglow", dependencies: ["AfterglowCore"]),
        .testTarget(name: "AfterglowTests", dependencies: ["AfterglowCore"]),
    ]
)
