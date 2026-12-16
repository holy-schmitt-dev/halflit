import Foundation
import PrivateBridge
import SchedulerCore

// The app's only door to PrivateBridge (docs/SPEC.md 2.4). It sends Night Shift, True Tone, display
// brightness and keyboard backlight changes to the XPC helper through HelperClient and never touches a
// private framework itself. This file does not import PlatformKit, whose `Feature` type shares a name
// with PrivateBridge's.

/// The result of one private feature change, without PrivateBridge types.
struct PrivateChange: Hashable, Sendable {
    enum Result: Hashable, Sendable {
        /// The helper set the value and read it back.
        case verified
        case unavailable(String)
        case failed(String)
    }

    let property: SceneProperty
    let name: String
    let result: Result
}

/// What the Schedule window shows for one private feature: its probe state, without PrivateBridge types.
struct PrivateFeatureStatus: Hashable, Sendable, Identifiable {
    enum State: Hashable, Sendable {
        case notChecked
        /// Classes, selectors and reads are fine, and this macOS build passed a hardware spike.
        case available
        /// Classes, selectors and reads are fine, but this macOS build has not passed a spike.
        case untested
        case unavailable(String)
        case degraded(String)
    }

    /// The config name used by the kill switch: nightShift, trueTone, displayBrightness, keyboardBacklight.
    let key: String
    let name: String
    var state: State
    var id: String { key }

    /// A feature this Mac cannot use gets no switch, only the reason. One the user turned off is not
    /// probed and also reports as unavailable, so it keeps its switch: that is the way back on.
    func offersSwitch(isOn: Bool) -> Bool {
        if isOn, case .unavailable = state { return false }
        return true
    }

    static let all: [PrivateFeatureStatus] = Feature.allCases.map {
        PrivateFeatureStatus(key: $0.rawValue, name: PrivateFeatureApplier.displayName($0), state: .notChecked)
    }
}

/// Probes the private features. The app uses the helper; tests use a fake.
@MainActor protocol PrivateFeatureProbing: AnyObject {
    /// Reports each feature once, on the main actor. A feature whose kill switch is off is not probed.
    func probe(disabled: Set<String>, completion: @escaping @MainActor @Sendable (PrivateFeatureStatus) -> Void)
}

/// Asks the helper to probe each feature. Probes only read; they never change a setting.
@MainActor final class HelperFeatureProber: PrivateFeatureProbing {
    private let client = HelperClient(switches: KillSwitches.allOff)

    func probe(disabled: Set<String>, completion: @escaping @MainActor @Sendable (PrivateFeatureStatus) -> Void) {
        client.update(switches: PrivateFeatureApplier.switches(disabled))
        for feature in Feature.allCases {
            client.probe(feature) { result in
                let status = PrivateFeatureStatus(key: feature.rawValue, name: PrivateFeatureApplier.displayName(feature),
                                                  state: Self.state(result))
                Task { @MainActor in completion(status) }
            }
        }
    }

    nonisolated private static func state(_ result: ProbeResult) -> PrivateFeatureStatus.State {
        if let degraded = result.degraded { return .degraded(degraded) }
        switch result.capability {
        case .available: return .available
        case .untested: return .untested
        case .unavailable(let reason): return .unavailable(reason)
        }
    }
}

/// Sends scene properties that need a private framework to the helper. Until the helper is bundled
/// into Halflit.app (a later manual step) every call reports the helper could not be reached.
@MainActor final class PrivateFeatureApplier {
    static let properties: Set<SceneProperty> = [.trueTone, .nightShift, .displayBrightness, .keyboardBacklight]

    private let client: HelperClient
    /// The warmth last sent with Night Shift on. Turning Night Shift off sends it again, so the user's
    /// warmth is not changed by an "off".
    private var lastWarmth: Double?

    init(disabled: Set<String>) {
        client = HelperClient(switches: Self.switches(disabled))
    }

    func update(disabled: Set<String>) { client.update(switches: Self.switches(disabled)) }

    /// Applies the private properties `scene` sets. `completion` runs once per property, on the main actor.
    func apply(_ scene: Scene, completion: @escaping @MainActor @Sendable ([PrivateChange]) -> Void) {
        for (property, feature, value) in requests(for: scene) {
            let name = Self.displayName(feature)
            client.set(feature, to: value) { outcome in
                let change = PrivateChange(property: property, name: name, result: Self.result(outcome))
                Task { @MainActor in completion([change]) }
            }
        }
    }

    private func requests(for scene: Scene) -> [(SceneProperty, Feature, FeatureValue)] {
        var result: [(SceneProperty, Feature, FeatureValue)] = []
        if let on = scene.trueTone { result.append((.trueTone, .trueTone, .toggle(on))) }
        if let nightShift = scene.nightShift {
            switch nightShift {
            case .on(let warmth):
                lastWarmth = warmth
                result.append((.nightShift, .nightShift, .nightShift(on: true, strength: warmth)))
            case .off:
                result.append((.nightShift, .nightShift, .nightShift(on: false, strength: offWarmth())))
            }
        }
        if let percent = scene.displayBrightness {
            result.append((.displayBrightness, .displayBrightness, .level(Double(percent) / 100)))
        }
        if let percent = scene.keyboardBacklight {
            result.append((.keyboardBacklight, .keyboardBacklight, .level(Double(percent) / 100)))
        }
        return result
    }

    private func offWarmth() -> Double {
        if let lastWarmth { return lastWarmth }
        if case .nightShift(_, let strength)? = client.rememberedOriginals[.nightShift] { return strength }
        return 0.5
    }

    nonisolated static func switches(_ disabled: Set<String>) -> KillSwitches {
        KillSwitches(disabled: Set(disabled.compactMap(Feature.init(rawValue:))))
    }

    nonisolated static func displayName(_ feature: Feature) -> String {
        switch feature {
        case .nightShift: "Night Shift"
        case .trueTone: "True Tone"
        case .displayBrightness: "Display brightness"
        case .keyboardBacklight: "Keyboard backlight"
        }
    }

    nonisolated private static func result(_ outcome: Outcome) -> PrivateChange.Result {
        switch outcome {
        case .verified, .unchanged: .verified
        case .disabled: .unavailable("Turned off in Settings")
        case .unavailable(let reason): .unavailable(reason)
        case .invalid(let reason), .degraded(let reason): .failed(reason)
        }
    }
}
