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

    private static func switches(_ disabled: Set<String>) -> KillSwitches {
        KillSwitches(disabled: Set(disabled.compactMap(Feature.init(rawValue:))))
    }

    private static func displayName(_ feature: Feature) -> String {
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
