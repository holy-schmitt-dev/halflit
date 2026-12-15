// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Halflit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "SchedulerCore", targets: ["SchedulerCore"]),
        .library(name: "PlatformKit", targets: ["PlatformKit"])
    ],
    targets: [
        // Pure Swift: solar math, rules, time zones, the desired-state function. No AppKit, no I/O.
        .target(name: "SchedulerCore"),
        // Public-API adapters (appearance, wallpaper, dev app themes), each behind a protocol.
        .target(name: "PlatformKit", dependencies: ["SchedulerCore"]),
        .testTarget(name: "SchedulerCoreTests", dependencies: ["SchedulerCore"]),
        .testTarget(name: "PlatformKitTests", dependencies: ["PlatformKit", "SchedulerCore"])
    ],
    swiftLanguageModes: [.v6]
)
