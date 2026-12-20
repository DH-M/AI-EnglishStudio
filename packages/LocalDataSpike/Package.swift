// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LocalDataSpike",
    // Package floor for the native probes and P2; the shipping app remains iOS 17+.
    platforms: [.iOS(.v13), .macOS(.v13)],
    products: [
        .library(name: "LocalDataSpike", targets: ["LocalDataSpike"]),
        .library(name: "StudioDomain", targets: ["StudioDomain"]),
        .library(name: "StudioData", targets: ["StudioData"]),
    ],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.6.1")],
    targets: [
        .target(name: "LocalDataSpike", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "StudioDomain"),
        .target(name: "StudioData", dependencies: ["StudioDomain", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "StudioDataTests", dependencies: ["StudioData", "StudioDomain", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "LocalDataSpikeTests", dependencies: [
            "LocalDataSpike", .product(name: "GRDB", package: "GRDB.swift"),
        ]),
    ]
)
