// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Halflit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "SchedulerCore", targets: ["SchedulerCore"])
    ],
    targets: [
        // Pure Swift: solar math, rules, time zones, the desired-state function. No AppKit, no I/O.
        .target(name: "SchedulerCore"),
        .testTarget(name: "SchedulerCoreTests", dependencies: ["SchedulerCore"])
    ],
    swiftLanguageModes: [.v6]
)
