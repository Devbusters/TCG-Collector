// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TCGCollector",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "TCGCollector")
    ]
)
