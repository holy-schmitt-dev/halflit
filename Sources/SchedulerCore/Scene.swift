import Foundation

public enum Appearance: String, Codable, CaseIterable, Sendable {
    case light, dark
}

public enum NightShift: Codable, Hashable, Sendable {
    case off
    /// Warmth from 0 (least warm) to 1 (warmest).
    case on(warmth: Double)
}

/// Image file paths to use as the desktop picture in light and dark appearance.
public struct WallpaperPair: Codable, Hashable, Sendable {
    public var lightImagePath: String?
    public var darkImagePath: String?

    public init(lightImagePath: String? = nil, darkImagePath: String? = nil) {
        self.lightImagePath = lightImagePath
        self.darkImagePath = darkImagePath
    }
}

/// Theme names per developer app. A nil entry leaves that app alone.
public struct DevThemes: Codable, Hashable, Sendable {
    public var terminal: String?
    public var iTerm2: String?
    public var vsCode: String?
    public var cursor: String?
    public var xcode: String?

    public init(terminal: String? = nil, iTerm2: String? = nil, vsCode: String? = nil, cursor: String? = nil, xcode: String? = nil) {
        self.terminal = terminal
        self.iTerm2 = iTerm2
        self.vsCode = vsCode
        self.cursor = cursor
        self.xcode = xcode
    }
}

/// The independently scheduled properties of a scene.
public enum SceneProperty: String, Codable, CaseIterable, Comparable, Sendable {
    case appearance, trueTone, nightShift, wallpaper, devThemes, displayBrightness, keyboardBacklight, focusShortcut, rampSeconds

    public static func < (lhs: SceneProperty, rhs: SceneProperty) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// A bundle of optional settings. A property left nil means "do not touch".
public struct Scene: Codable, Hashable, Sendable {
    public var appearance: Appearance?
    public var trueTone: Bool?
    public var nightShift: NightShift?
    public var wallpaper: WallpaperPair?
    public var devThemes: DevThemes?
    /// Percent, 0 to 100.
    public var displayBrightness: Int?
    /// Percent, 0 to 100.
    public var keyboardBacklight: Int?
    /// Name of a Shortcut to run (for example one that sets a Focus).
    public var focusShortcut: String?
    /// How long brightness and warmth changes ramp, 0 to `Scene.maxRampSeconds`.
    public var rampSeconds: Int?

    public static let maxRampSeconds = 4 * 3600

    public init(
        appearance: Appearance? = nil, trueTone: Bool? = nil, nightShift: NightShift? = nil,
        wallpaper: WallpaperPair? = nil, devThemes: DevThemes? = nil, displayBrightness: Int? = nil,
        keyboardBacklight: Int? = nil, focusShortcut: String? = nil, rampSeconds: Int? = nil
    ) {
        self.appearance = appearance
        self.trueTone = trueTone
        self.nightShift = nightShift
        self.wallpaper = wallpaper
        self.devThemes = devThemes
        self.displayBrightness = displayBrightness
        self.keyboardBacklight = keyboardBacklight
        self.focusShortcut = focusShortcut
        self.rampSeconds = rampSeconds
    }

    /// Copies one property's value (set or unset) from `other`.
    public mutating func copy(_ property: SceneProperty, from other: Scene) {
        switch property {
        case .appearance: appearance = other.appearance
        case .trueTone: trueTone = other.trueTone
        case .nightShift: nightShift = other.nightShift
        case .wallpaper: wallpaper = other.wallpaper
        case .devThemes: devThemes = other.devThemes
        case .displayBrightness: displayBrightness = other.displayBrightness
        case .keyboardBacklight: keyboardBacklight = other.keyboardBacklight
        case .focusShortcut: focusShortcut = other.focusShortcut
        case .rampSeconds: rampSeconds = other.rampSeconds
        }
    }

    public func only(_ property: SceneProperty) -> Scene {
        var s = Scene()
        s.copy(property, from: self)
        return s
    }

    public func isSet(_ property: SceneProperty) -> Bool { only(property) != Scene() }

    public var setProperties: Set<SceneProperty> { Set(SceneProperty.allCases.filter(isSet)) }

    public var isEmpty: Bool { self == Scene() }

    /// This scene with every property that `newer` sets replaced by the newer value.
    public func merging(_ newer: Scene) -> Scene {
        var result = self
        for p in newer.setProperties { result.copy(p, from: newer) }
        return result
    }

    /// This scene with the given properties unset.
    public func removing(_ properties: Set<SceneProperty>) -> Scene {
        var result = self
        for p in properties { result.copy(p, from: Scene()) }
        return result
    }

    /// The properties this scene sets whose value differs from `current`: what applying it would change.
    public func differences(from current: Scene) -> Scene {
        var result = Scene()
        for p in setProperties where only(p) != current.only(p) { result.copy(p, from: self) }
        return result
    }

    public func validate() throws(ValidationError) {
        if case .on(let warmth) = nightShift, !(warmth.isFinite && (0...1).contains(warmth)) {
            throw .warmthOutOfRange(warmth)
        }
        if let v = displayBrightness, !(0...100).contains(v) { throw .percentOutOfRange(.displayBrightness, v) }
        if let v = keyboardBacklight, !(0...100).contains(v) { throw .percentOutOfRange(.keyboardBacklight, v) }
        if let v = rampSeconds, !(0...Scene.maxRampSeconds).contains(v) { throw .rampOutOfRange(v) }
    }
}

public enum ValidationError: Error, Hashable, Sendable {
    case unsupportedSchemaVersion(Int)
    case invalidTime(LocalTime)
    case offsetOutOfRange(Int)
    case warmthOutOfRange(Double)
    case percentOutOfRange(SceneProperty, Int)
    case rampOutOfRange(Int)
    case duplicateRuleID(UUID)
}
