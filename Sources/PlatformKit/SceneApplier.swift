import Foundation
import SchedulerCore

/// Something a scene can change, in the order `SceneApplier` applies it.
public enum Feature: Hashable, Sendable {
    case appearance, trueTone, nightShift, wallpaper, devTheme(DevApp), displayBrightness, keyboardBacklight, focusShortcut
}

public enum FeatureResult: Hashable, Sendable {
    case applied
    /// Nothing to do, with the reason (already set, or a note for the user).
    case skipped(String)
    /// Cannot be applied right now (switched off, not installed, not running, not in this build).
    case unavailable(String)
    case failed(String)
}

public struct FeatureOutcome: Hashable, Sendable {
    public let feature: Feature
    public let result: FeatureResult
}

/// Applies the properties a scene sets, and only those, in a fixed order: appearance first (the
/// wallpaper and dev themes follow it), then wallpaper, then dev themes in `DevApp` order. A failed
/// feature is reported and the rest still run. A nil adapter means that feature is switched off.
@MainActor public final class SceneApplier {
    static let notInThisBuild = FeatureResult.unavailable("Not available in this build")

    public var appearance: (any AppearanceAdapter)?
    public var wallpaper: WallpaperController?
    public var devThemes: [any DevThemeAdapter]

    public init(appearance: (any AppearanceAdapter)? = nil, wallpaper: WallpaperController? = nil, devThemes: [any DevThemeAdapter] = []) {
        self.appearance = appearance
        self.wallpaper = wallpaper
        self.devThemes = devThemes
    }

    public func apply(_ scene: Scene) -> [FeatureOutcome] {
        var outcomes: [FeatureOutcome] = []
        func record(_ feature: Feature, _ result: FeatureResult) { outcomes.append(FeatureOutcome(feature: feature, result: result)) }

        // The appearance the wallpaper and themes should match: the scene's if it is in effect,
        // else whatever the system shows now.
        var effective: Appearance?
        if let target = scene.appearance {
            let result = applyAppearance(target)
            record(.appearance, result)
            switch result {
            case .applied, .skipped: effective = target
            case .unavailable, .failed: break
            }
        }
        if effective == nil, scene.wallpaper != nil || scene.devThemes != nil {
            effective = try? appearance?.current()
        }

        if scene.trueTone != nil { record(.trueTone, Self.notInThisBuild) }
        if scene.nightShift != nil { record(.nightShift, Self.notInThisBuild) }
        if let pair = scene.wallpaper {
            record(.wallpaper, wallpaper?.apply(pair, appearance: effective) ?? .unavailable("Wallpaper switching is off"))
        }
        if let themes = scene.devThemes {
            for app in DevApp.allCases {
                guard let theme = app.theme(in: themes) else { continue }
                let adapter = devThemes.first { $0.app == app }
                record(.devTheme(app), adapter?.apply(theme: theme, appearance: effective)
                    ?? .unavailable("\(app.displayName) theme switching is off"))
            }
        }
        if scene.displayBrightness != nil { record(.displayBrightness, Self.notInThisBuild) }
        if scene.keyboardBacklight != nil { record(.keyboardBacklight, Self.notInThisBuild) }
        if scene.focusShortcut != nil { record(.focusShortcut, Self.notInThisBuild) }
        return outcomes
    }

    /// Restores the wallpaper and each dev theme adapter. One failure does not stop the others.
    public func restore() -> [FeatureOutcome] {
        var outcomes: [FeatureOutcome] = []
        func run(_ feature: Feature, _ body: () throws -> Void) {
            do {
                try body()
                outcomes.append(FeatureOutcome(feature: feature, result: .applied))
            } catch {
                outcomes.append(FeatureOutcome(feature: feature, result: .failed("\(error)")))
            }
        }
        if let wallpaper { run(.wallpaper) { try wallpaper.restore() } }
        for adapter in devThemes { run(.devTheme(adapter.app)) { try adapter.restore() } }
        return outcomes
    }

    private func applyAppearance(_ target: Appearance) -> FeatureResult {
        guard let appearance else { return .unavailable("Appearance switching is off") }
        if appearance.macOSAutoIsOn() {
            return .unavailable("macOS Appearance is set to Auto, so macOS switches by itself. Choose Light or Dark in System Settings > Appearance to let Halflit switch.")
        }
        do {
            if try appearance.current() == target { return .skipped("Already \(target.rawValue)") }
            try appearance.set(target)
            return .applied
        } catch {
            return .failed("\(error)")
        }
    }
}
