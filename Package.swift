// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Karb",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Karb", path: "Sources/Karb"),
        .testTarget(name: "KarbTests", dependencies: ["Karb"], path: "Tests/KarbTests"),
    ]
)
