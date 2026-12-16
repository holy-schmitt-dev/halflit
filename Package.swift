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
        // The hooks grammar shared by the app and the CLI: command, URL and request parsing and
        // validation, replies, the status text and the read-only saved-file reader. Pure except the
        // distributed notification transport (IPCTransport.swift).
        .target(name: "HalflitHooks", dependencies: ["SchedulerCore"]),
        // The menu bar app. Reaches PrivateBridge only through HelperClient, in one file (PrivateFeatures.swift).
        // Bundles the OFL fonts (Space Grotesk, Geist; licenses in LICENSES/), registered at launch.
        .executableTarget(name: "HalflitApp", dependencies: ["SchedulerCore", "PlatformKit", "PrivateBridge", "HalflitHooks"],
                          resources: [.copy("Resources/Fonts")]),
        // The halflit command line. Talks to the app over distributed notifications; no network.
        .executableTarget(name: "halflit", dependencies: ["HalflitHooks"]),
        .testTarget(name: "HalflitAppTests", dependencies: ["HalflitApp", "SchedulerCore", "PlatformKit", "HalflitHooks"]),
        .testTarget(name: "HalflitCLITests", dependencies: ["HalflitHooks", "SchedulerCore"]),
        .testTarget(name: "PrivateBridgeTests", dependencies: ["PrivateBridge"]),
        .testTarget(name: "SchedulerCoreTests", dependencies: ["SchedulerCore"]),
        .testTarget(name: "PlatformKitTests", dependencies: ["PlatformKit", "SchedulerCore"])
    ],
    swiftLanguageModes: [.v6]
)
