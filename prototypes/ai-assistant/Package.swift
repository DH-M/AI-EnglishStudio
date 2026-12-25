// swift-tools-version: 5.9
import PackageDescription

// Local-only proposed AI contracts and test hosts. Not an app dependency.
let package = Package(
    name: "AI08Prototype",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "AI08Core", targets: ["AI08Core"])],
    targets: [
        .target(name: "AI08Core"),
        .testTarget(name: "AI08CoreTests", dependencies: ["AI08Core"])
    ]
)
