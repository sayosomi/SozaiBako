// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SozaiCho",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SozaiCore"),
        .executableTarget(name: "SozaiCho", dependencies: ["SozaiCore"]),
        .testTarget(name: "SozaiCoreTests", dependencies: ["SozaiCore"]),
    ]
)
