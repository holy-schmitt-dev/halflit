// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Halflit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "SchedulerCore", targets: ["SchedulerCore"]),
        .library(name: "PlatformKit", targets: ["PlatformKit"]),
        .library(name: "PrivateBridge", targets: ["PrivateBridge"])
    ],
    targets: [
        // Pure Swift: solar math, rules, time zones, the desired-state function. No AppKit, no I/O.
        .target(name: "SchedulerCore"),
        // Public-API adapters (appearance, wallpaper, dev app themes), each behind a protocol.
        .target(name: "PlatformKit", dependencies: ["SchedulerCore"]),
        // The only place a private framework is touched (docs/SPEC.md 2.4). Loaded at run time, never linked.
        .target(name: "PrivateBridge"),
        // The XPC service that hosts PrivateBridge. Bundling it into the app is a later manual step.
        .executableTarget(name: "HalflitHelper", dependencies: ["PrivateBridge"]),
        // The menu bar app. Reaches PrivateBridge only through HelperClient, in one file (PrivateFeatures.swift).
        .executableTarget(name: "HalflitApp", dependencies: ["SchedulerCore", "PlatformKit", "PrivateBridge"]),
        .testTarget(name: "HalflitAppTests", dependencies: ["HalflitApp", "SchedulerCore", "PlatformKit"]),
        .testTarget(name: "PrivateBridgeTests", dependencies: ["PrivateBridge"]),
        .testTarget(name: "SchedulerCoreTests", dependencies: ["SchedulerCore"]),
        .testTarget(name: "PlatformKitTests", dependencies: ["PlatformKit", "SchedulerCore"])
    ],
    swiftLanguageModes: [.v6]
)
