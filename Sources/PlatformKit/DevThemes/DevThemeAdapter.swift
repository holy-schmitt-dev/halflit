import Foundation
import SchedulerCore

public enum DevApp: String, CaseIterable, Codable, Sendable {
    case terminal, iTerm2, vsCode, cursor, xcode

    public var displayName: String {
        switch self {
        case .terminal: "Terminal"
        case .iTerm2: "iTerm2"
        case .vsCode: "VS Code"
        case .cursor: "Cursor"
        case .xcode: "Xcode"
        }
    }

    /// This app's theme name in a scene, or nil to leave the app alone.
    public func theme(in themes: DevThemes) -> String? {
        switch self {
        case .terminal: themes.terminal
        case .iTerm2: themes.iTerm2
        case .vsCode: themes.vsCode
        case .cursor: themes.cursor
        case .xcode: themes.xcode
        }
    }
}

/// Switches one developer app's theme. Adapters never throw from `apply`; they report a result.
@MainActor public protocol DevThemeAdapter: AnyObject {
    var app: DevApp { get }
    /// Applies `theme`. `appearance` is the system appearance the theme is meant for, nil if unknown.
    func apply(theme: String, appearance: Appearance?) -> FeatureResult
    /// Puts back what Halflit changed, leaving anything the user changed since.
    func restore() throws
}

/// iTerm2 can keep separate colors for light and dark mode inside one profile and switch them with
/// the system appearance, so Halflit does not change iTerm2 itself (docs/SPEC.md 6.3).
@MainActor public final class ITerm2ThemeAdapter: DevThemeAdapter {
    public let app = DevApp.iTerm2
    public static let note = "iTerm2 is not changed by Halflit. Turn on separate light and dark mode colors in its profile's Colors settings, and iTerm2 follows the appearance Halflit sets."

    public init() {}

    public func apply(theme: String, appearance: Appearance?) -> FeatureResult { .skipped(Self.note) }

    public func restore() {}
}
