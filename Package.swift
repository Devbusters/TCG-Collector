// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TCGCollector",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.1")
    ],
    targets: [
        .executableTarget(name: "TCGCollector", dependencies: ["CatalogueKit"]),
        .target(
            name: "CatalogueKit",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            linkerSettings: [.linkedLibrary("z")]
        ),
        .testTarget(name: "CatalogueKitTests", dependencies: ["CatalogueKit"]),
    ]
)
