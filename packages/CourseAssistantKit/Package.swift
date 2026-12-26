// swift-tools-version: 5.9
import PackageDescription

// No remote dependencies, course database imports, application entry point or test fixtures in Release.
let package = Package(name: "CourseAssistantKit", platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "CourseAssistantKit", targets: ["CourseAssistantKit"])],
    targets: [.target(name: "CourseAssistantKit"),
              .testTarget(name: "CourseAssistantKitTests", dependencies: ["CourseAssistantKit"])])
