// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TCGCollector",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "TCGCollector", targets: ["TCGCollector"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.1")
    ],
    targets: [
        .executableTarget(name: "TCGCollector", dependencies: ["CatalogueKit", "CollectionKit"]),
        // Makes the catalogue that is included in the app. See scripts/build-dmg.sh.
        .executableTarget(name: "MakeCatalogue", dependencies: ["CatalogueKit"]),
        // Card data, which can be downloaded again at any time, and past prices, which can't.
        .target(
            name: "CatalogueKit",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            linkerSettings: [.linkedLibrary("z")]
        ),
        // The cards someone owns. Nothing here can be downloaded again.
        .target(
            name: "CollectionKit",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        .target(name: "Samples", path: "Tests/Samples", linkerSettings: [.linkedLibrary("z")]),
        .testTarget(name: "CatalogueKitTests", dependencies: ["CatalogueKit", "Samples"]),
        .testTarget(name: "CollectionKitTests", dependencies: ["CollectionKit"]),
        .testTarget(name: "TCGCollectorTests", dependencies: ["TCGCollector", "Samples"]),
    ]
)
