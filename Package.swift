// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Yomicchi",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "YomiCore"),
        .executableTarget(name: "yomi", dependencies: ["YomiCore"]),
        .executableTarget(name: "Yomicchi", dependencies: ["YomiCore"]),
    ],
    swiftLanguageModes: [.v5]
)
