// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LocalDataSpike",
    // Package compatibility only; the shipping application's OS floor is undecided.
    platforms: [.iOS(.v13), .macOS(.v13)],
    products: [.library(name: "LocalDataSpike", targets: ["LocalDataSpike"])],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.6.1")],
    targets: [
        .target(name: "LocalDataSpike", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "LocalDataSpikeTests", dependencies: [
            "LocalDataSpike", .product(name: "GRDB", package: "GRDB.swift"),
        ]),
    ]
)
