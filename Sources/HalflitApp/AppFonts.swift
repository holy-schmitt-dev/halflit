import CoreText
import Foundation
import SwiftUI

/// The bundled fonts of the "edge is the control" design (docs/DESIGN.md "Tokens"): Space Grotesk
/// SemiBold for display, Geist for everything else, both under the SIL Open Font License 1.1
/// (LICENSES/). They are registered for this process only, from the app's own resources; nothing is
/// ever downloaded. A font that is missing or does not register falls back to the system font.
@MainActor enum AppFonts {
    enum Face: String, CaseIterable, Sendable {
        case display = "SpaceGrotesk-SemiBold"
        case text = "Geist-Regular"
        case textMedium = "Geist-Medium"
        case textSemibold = "Geist-SemiBold"

        var fileName: String { "\(rawValue).ttf" }

        /// The PostScript name, used when the face is already registered in this process.
        var postScriptName: String { rawValue }
    }

    /// The resource bundle SwiftPM builds for this target.
    static let bundleName = "Halflit_HalflitApp.bundle"

    /// The faces registered and usable now.
    private(set) static var registered: Set<Face> = []

    /// Registers the fonts in the app's resource bundle. Called once at launch.
    static func registerBundled() {
        register(directory: fontsDirectory(in: [Bundle.main.resourceURL, Bundle.main.bundleURL,
                                                Bundle.main.executableURL?.deletingLastPathComponent()]))
    }

    /// The Fonts folder inside the resource bundle next to any of `places`: in Halflit.app it is in
    /// Contents/Resources, and after `swift build` it is next to the executable.
    static func fontsDirectory(in places: [URL?]) -> URL? {
        for place in places.compactMap({ $0 }) {
            let bundle = place.appending(path: bundleName, directoryHint: .isDirectory)
            for fonts in [bundle.appending(path: "Fonts"), bundle.appending(path: "Contents/Resources/Fonts")] {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: fonts.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    return fonts
                }
            }
        }
        return nil
    }

    /// Registers each face found in `directory` for this process and returns the faces now usable.
    /// Faces that are missing or fail to register are left out; the rest still register.
    @discardableResult
    static func register(directory: URL?) -> Set<Face> {
        registered = []
        guard let directory else { return [] }
        for face in Face.allCases {
            let url = directory.appending(path: face.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            var error: Unmanaged<CFError>?
            let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
            // A second registration in the same process reports "already registered"; the font is usable.
            if ok || code == CTFontManagerError.alreadyRegistered.rawValue { registered.insert(face) }
        }
        return registered
    }

    // MARK: Fonts

    /// The text style a size scales with, so the bundled fonts follow the system text size the way
    /// the matching system font does. The design size stays the size at the default text size.
    static func textStyle(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case 34...: .largeTitle
        case 26..<34: .title
        case 20..<26: .title2
        case 16..<20: .title3
        case 14..<16: .body
        case 12.5..<14: .callout
        case 11.5..<12.5: .subheadline
        case 10.5..<11.5: .footnote
        default: .caption
        }
    }

    /// Space Grotesk SemiBold at `size`, with tabular figures.
    static func display(_ size: CGFloat) -> Font {
        registered.contains(.display) ? .custom(Face.display.postScriptName, size: size, relativeTo: textStyle(for: size)).monospacedDigit()
            : .system(textStyle(for: size), weight: .semibold).monospacedDigit()
    }

    /// The Geist face for a weight: 600 and heavier semibold, 500 medium, otherwise regular.
    static func face(for weight: Font.Weight) -> Face {
        if weight == .semibold || weight == .bold || weight == .heavy || weight == .black { return .textSemibold }
        if weight == .medium { return .textMedium }
        return .text
    }

    /// Geist at `size` in `weight`, with tabular figures so every time lines up.
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let face = face(for: weight)
        return registered.contains(face) ? .custom(face.postScriptName, size: size, relativeTo: textStyle(for: size)).monospacedDigit()
            : .system(textStyle(for: size), weight: weight).monospacedDigit()
    }
}
