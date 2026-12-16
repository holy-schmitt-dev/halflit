import Foundation
import PlatformKit
import SchedulerCore
import ServiceManagement
import XCTest
@testable import HalflitApp

// Fakes for every system seam the app uses. Tests never build the real ones (SafetyTests checks this).

@MainActor final class FakeApplier: SceneApplying {
    /// What the "system" shows. Applying appearance changes it, like the real system would.
    var observed = Scene()
    var applied: [Scene] = []
    var results: [SceneProperty: FeatureResult] = [:]
    var originals = Originals()

    /// macOS Appearance Auto as the fake system has it, and how many times a takeover turned it off.
    var macOSAuto = false
    var takeovers = 0
    var takeoverFails = false

    func turnOffMacOSAuto() throws {
        if takeoverFails { throw PlatformError("macOS still reports Appearance as Auto after turning it off") }
        takeovers += 1
        macOSAuto = false
        results[.appearance] = nil
    }

    func observe() -> Scene { observed }

    func apply(_ scene: Scene, completion: @escaping @MainActor @Sendable ([AppliedFeature]) -> Void) {
        applied.append(scene)
        let reports = scene.setProperties.sorted().map { property in
            AppliedFeature(property: property, name: property.rawValue, result: results[property] ?? .applied)
        }
        if let appearance = scene.appearance, (results[.appearance] ?? .applied) == .applied {
            observed.appearance = appearance
        }
        completion(reports)
    }
}

@MainActor final class FakeSignals: GuardSignals {
    var active: Set<GuardSignal> = []
    var reads = 0
    func activeSignals() -> Set<GuardSignal> {
        reads += 1
        return active
    }
}

@MainActor final class FakeWake: WakeScheduler {
    private(set) var armed: Date?
    private var action: (@MainActor @Sendable () -> Void)?

    func schedule(at date: Date, _ action: @escaping @MainActor @Sendable () -> Void) {
        armed = date
        self.action = action
    }

    func fire() { action?() }
}

@MainActor final class FakeFixer: LocationFixing {
    var permission: LocationPermission = .notDetermined
    var onPermissionChange: (() -> Void)?
    var permissionRequests = 0
    var fixRequests = 0
    var nextFix: Coordinate?

    func requestPermission() { permissionRequests += 1 }

    func requestFix(_ completion: @escaping @MainActor (Coordinate?) -> Void) {
        fixRequests += 1
        completion(nextFix)
    }
}

@MainActor final class FakeLoginService: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    var registerError: (any Error)?
    /// Status after a successful register.
    var statusAfterRegister: SMAppService.Status = .enabled
    var registers = 0
    var unregisters = 0
    var settingsOpened = 0

    func register() throws {
        registers += 1
        if let registerError { throw registerError }
        status = statusAfterRegister
    }

    func unregister() throws {
        unregisters += 1
        status = .notRegistered
    }

    func openLoginItemsSettings() { settingsOpened += 1 }
}

@MainActor final class FakeActivation: ActivationPolicyControlling {
    var calls: [Bool] = []
    func setRegular(_ regular: Bool) { calls.append(regular) }
}

/// A clock tests move by hand.
@MainActor final class TestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}

let chicago = TimeZone(identifier: "America/Chicago")!

/// An instant in Chicago local time.
func chicagoTime(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Double = 0) -> Date {
    ZoneMath.instant(LocalDate(year: year, month: month, day: day), LocalTime(hour: hour, minute: minute), in: chicago)
        .addingTimeInterval(second)
}

/// Light at 7:00, Dark at 19:00, every day.
func dayNightRules() -> [Rule] {
    [
        Rule(name: "Morning", trigger: .fixed(time: LocalTime(hour: 7, minute: 0)), scene: Scene(appearance: .light)),
        Rule(name: "Evening", trigger: .fixed(time: LocalTime(hour: 19, minute: 0)), scene: Scene(appearance: .dark))
    ]
}

extension XCTestCase {
    /// A fresh temporary directory, removed when the test ends.
    func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "halflit-app-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}
