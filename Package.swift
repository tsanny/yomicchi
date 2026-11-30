// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Yomiscan",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "YomiCore"),
        .executableTarget(name: "yomi", dependencies: ["YomiCore"]),
        .executableTarget(name: "Yomiscan", dependencies: ["YomiCore"]),
    ],
    swiftLanguageModes: [.v5]
)
