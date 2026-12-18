import AppKit
import Foundation
import XCTest

/// Checks the packaging inputs (scripts/package-app.sh and the Info.plist templates in Packaging/)
/// without running the script, codesign or the app. Read-only.
final class PackagingScriptTests: XCTestCase {
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func text(_ relativePath: String) throws -> String {
        try String(contentsOf: Self.repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }

    func plist(_ relativePath: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repoRoot.appendingPathComponent(relativePath))
        let value = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try XCTUnwrap(value as? [String: Any], "\(relativePath) is not a dictionary")
    }

    func testScriptIsBashAndResolvesTheRepoFromItsOwnLocation() throws {
        let script = try text("scripts/package-app.sh")
        XCTAssertTrue(script.hasPrefix("#!/usr/bin/env bash\n"))
        XCTAssertTrue(script.contains("set -euo pipefail"))
        XCTAssertTrue(script.contains("${BASH_SOURCE[0]}"))
        XCTAssertTrue(script.contains("$ROOT/dist"))
        XCTAssertFalse(script.contains("/Users/"))
        XCTAssertFalse(script.contains("xcodebuild"))
        for product in ["HalflitApp", "HalflitHelper", "halflit"] {
            XCTAssertTrue(script.contains(product))
        }
        XCTAssertTrue(script.contains("swift build -c release --product"))
    }

    func testScriptLaysOutTheBundle() throws {
        let script = try text("scripts/package-app.sh")
        for piece in [
            "Halflit.app",
            "CONTENTS=\"$APP/Contents\"",
            "XPC=\"$CONTENTS/XPCServices/HalflitHelper.xpc\"",
            "\"$CONTENTS/MacOS/HalflitApp\"",
            "\"$CONTENTS/MacOS/halflit\"",
            "\"$CONTENTS/Info.plist\"",
            "\"$CONTENTS/PkgInfo\"",
            "\"$XPC/Contents/MacOS/HalflitHelper\"",
            "\"$XPC/Contents/Info.plist\"",
            "Packaging/Halflit-Info.plist",
            "Packaging/HalflitHelper-Info.plist"
        ] {
            XCTAssertTrue(script.contains(piece), "script is missing \(piece)")
        }
    }

    func testScriptBundlesTheFontsBeforeSigning() throws {
        let script = try text("scripts/package-app.sh")
        let copy = try XCTUnwrap(script.range(of: "cp -R \"$BIN/$FONTS_BUNDLE\" \"$CONTENTS/Resources/$FONTS_BUNDLE\""))
        let sign = try XCTUnwrap(script.range(of: "codesign --force --sign - --timestamp=none \"$APP\""))
        XCTAssertLessThan(copy.lowerBound, sign.lowerBound)
        XCTAssertTrue(script.contains("FONTS_BUNDLE=\"Halflit_HalflitApp.bundle\""))
        for font in ["SpaceGrotesk-SemiBold", "Geist-Regular", "Geist-Medium", "Geist-SemiBold"] {
            XCTAssertTrue(script.contains(font), "script does not check for \(font)")
        }
    }

    func testScriptBundlesTheFontLicensesAndNoticesBeforeSigning() throws {
        let script = try text("scripts/package-app.sh")
        let licenses = try XCTUnwrap(script.range(of: "cp -R \"$ROOT/LICENSES\" \"$CONTENTS/Resources/LICENSES\""))
        let notices = try XCTUnwrap(script.range(of: "cp \"$ROOT/THIRD_PARTY.md\" \"$CONTENTS/Resources/THIRD_PARTY.md\""))
        let sign = try XCTUnwrap(script.range(of: "codesign --force --sign - --timestamp=none \"$APP\""))
        XCTAssertLessThan(licenses.lowerBound, sign.lowerBound)
        XCTAssertLessThan(notices.lowerBound, sign.lowerBound)
        for license in ["OFL-Geist.txt", "OFL-SpaceGrotesk.txt"] {
            XCTAssertTrue(script.contains("missing license LICENSES/$license") && script.contains(license), "script does not check for \(license)")
        }
        XCTAssertTrue(script.contains("missing THIRD_PARTY.md"))
    }

    func testScriptSignsAdHocInsideOutAndVerifies() throws {
        let script = try text("scripts/package-app.sh")
        let helper = try XCTUnwrap(script.range(of: "codesign --force --sign - --timestamp=none \"$XPC\""))
        let cli = try XCTUnwrap(script.range(of: "codesign --force --sign - --timestamp=none --identifier com.holyschmittstudios.Halflit.cli \"$CONTENTS/MacOS/halflit\""))
        let app = try XCTUnwrap(script.range(of: "codesign --force --sign - --timestamp=none \"$APP\""))
        XCTAssertLessThan(helper.lowerBound, cli.lowerBound)
        XCTAssertLessThan(cli.lowerBound, app.lowerBound)
        XCTAssertFalse(script.contains("--entitlements"))
        XCTAssertTrue(script.contains("codesign --verify --deep --strict"))
        XCTAssertTrue(script.contains("plutil -lint \"$CONTENTS/Info.plist\""))
        XCTAssertTrue(script.contains("plutil -lint \"$XPC/Contents/Info.plist\""))
    }

    func testScriptNeverLaunchesOrReachesTheNetwork() throws {
        let lines = try text("scripts/package-app.sh").split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        for line in lines {
            for word in ["open ", "curl", "wget", "git ", "sudo", "launchctl", "notarytool", "~/"] {
                XCTAssertFalse(line.contains(word), "script line uses \(word): \(line)")
            }
        }
    }

    func testAppInfoPlist() throws {
        let info = try plist("Packaging/Halflit-Info.plist")
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "com.holyschmittstudios.Halflit")
        XCTAssertEqual(info["CFBundleExecutable"] as? String, "HalflitApp")
        XCTAssertEqual(info["CFBundleName"] as? String, "Halflit")
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "Halflit")
        XCTAssertEqual(info["CFBundlePackageType"] as? String, "APPL")
        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, "0.1.3")
        XCTAssertEqual(info["CFBundleVersion"] as? String, "4")
        XCTAssertEqual(info["LSMinimumSystemVersion"] as? String, "26.0")
        XCTAssertEqual(info["LSUIElement"] as? Bool, true)
        let types = try XCTUnwrap(info["CFBundleURLTypes"] as? [[String: Any]])
        XCTAssertEqual(types.count, 1)
        XCTAssertEqual(types.first?["CFBundleURLSchemes"] as? [String], ["halflit"])
        let location = try XCTUnwrap(info["NSLocationWhenInUseUsageDescription"] as? String)
        XCTAssertTrue(location.contains("sunrise and sunset"))
        XCTAssertTrue(location.contains("this Mac"))
    }

    func testHelperInfoPlist() throws {
        let info = try plist("Packaging/HalflitHelper-Info.plist")
        XCTAssertEqual(info["CFBundlePackageType"] as? String, "XPC!")
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "com.holyschmittstudios.Halflit.Helper")
        XCTAssertEqual(info["CFBundleExecutable"] as? String, "HalflitHelper")
        let service = try XCTUnwrap(info["XPCService"] as? [String: Any])
        XCTAssertEqual(service["ServiceType"] as? String, "Application")
    }

    func testPackagingInputsArePublicSafe() throws {
        for path in ["scripts/package-app.sh", "Packaging/Halflit-Info.plist", "Packaging/HalflitHelper-Info.plist"] {
            let content = try text(path)
            XCTAssertFalse(content.contains("/Users/"), "\(path) has a home path")
            XCTAssertNil(content.range(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, options: .regularExpression),
                         "\(path) has an email address")
        }
    }
    /// Every size in the app icon is the whole light icon, scaled down. v0.1.0 shipped an icon whose
    /// sizes below 1024 px were the top-left corner of the 1024 px image or empty, so Finder showed a
    /// gray tile with a yellow wedge.
    func testAppIconHasTheWholeArtworkAtEverySize() throws {
        let data = try Data(contentsOf: Self.repoRoot.appendingPathComponent("Packaging/AppIcon/Halflit.icns"))
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "icns")
        var images: [String: NSBitmapImageRep] = [:]
        var offset = 8
        while offset + 8 <= data.count {
            let type = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
            let length = Int(data[(offset + 4)..<(offset + 8)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            guard length >= 8, offset + length <= data.count else { return XCTFail("bad icns element \(type)") }
            let body = data.subdata(in: (offset + 8)..<(offset + length))
            if let rep = NSBitmapImageRep(data: body) { images[type] = rep }
            offset += length
        }
        let pngTypes = ["ic11", "ic12", "ic07", "ic13", "ic08", "ic14", "ic09", "ic10"]
        let expected: [String: Int] = ["ic04": 16, "ic05": 32, "ic11": 32, "ic12": 64, "ic07": 128,
                                       "ic13": 256, "ic08": 256, "ic14": 512, "ic09": 512, "ic10": 1024]
        for (type, size) in expected.sorted(by: { $0.key < $1.key }) {
            guard let rep = images[type] else {
                XCTAssertFalse(pngTypes.contains(type), "missing \(type)")
                continue
            }
            XCTAssertEqual(rep.pixelsWide, size, "\(type) width")
            XCTAssertEqual(rep.pixelsHigh, size, "\(type) height")
            // The artwork is an 824/1024 tile centered on the canvas: it spans about 10% to 90%.
            var minX = size, maxX = -1, maxY = -1
            var whiteRight = 0, navyLeft = 0
            for y in 0..<size {
                for x in 0..<size {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    if c.alphaComponent > 0.5 {
                        minX = min(minX, x); maxX = max(maxX, x); maxY = max(maxY, y)
                    }
                    // Middle row of the circle: navy on the left half, white on the right half.
                    if y == size / 2, c.alphaComponent > 0.9 {
                        if x > size * 55 / 100, x < size * 68 / 100, c.redComponent > 0.9, c.greenComponent > 0.9 { whiteRight += 1 }
                        if x > size * 32 / 100, x < size * 45 / 100, c.blueComponent < 0.3, c.redComponent < 0.2 { navyLeft += 1 }
                    }
                }
            }
            XCTAssertGreaterThanOrEqual(maxX, size * 85 / 100, "\(type): artwork is cut off on the right")
            XCTAssertGreaterThanOrEqual(maxY, size * 85 / 100, "\(type): artwork is cut off at the bottom")
            XCTAssertLessThanOrEqual(minX, size * 15 / 100, "\(type): artwork is cut off on the left")
            XCTAssertGreaterThan(whiteRight, 0, "\(type): the circle's white right half is missing")
            XCTAssertGreaterThan(navyLeft, 0, "\(type): the circle's navy left half is missing")
        }
    }

    /// Every image in an .icns file, keyed by pixel size. Reads the PNG elements directly and takes
    /// the 16 px and 32 px ARGB elements (ic04, ic05), which NSBitmapImageRep cannot read, from the
    /// representations NSImage loads from the whole file.
    func iconImages(_ data: Data) throws -> [Int: NSBitmapImageRep] {
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "icns")
        var images: [Int: NSBitmapImageRep] = [:]
        var offset = 8
        while offset + 8 <= data.count {
            let type = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
            let length = Int(data[(offset + 4)..<(offset + 8)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            guard length >= 8, offset + length <= data.count else { XCTFail("bad icns element \(type)"); break }
            let body = data.subdata(in: (offset + 8)..<(offset + length))
            if let rep = NSBitmapImageRep(data: body) { images[rep.pixelsWide] = rep }
            offset += length
        }
        let all = try XCTUnwrap(NSImage(data: data), "the .icns does not load as an image")
        for case let rep as NSBitmapImageRep in all.representations where images[rep.pixelsWide] == nil {
            images[rep.pixelsWide] = rep
        }
        return images
    }

    /// Corners and the padding around the tile are fully transparent at every size. v0.1.1 shipped
    /// an icon whose area outside the rounded tile was opaque white, so Finder and the Dock showed a
    /// white square behind it.
    func testAppIconCornersAreTransparentAtEverySize() throws {
        let data = try Data(contentsOf: Self.repoRoot.appendingPathComponent("Packaging/AppIcon/Halflit.icns"))
        let images = try iconImages(data)
        XCTAssertEqual(Set(images.keys), [16, 32, 64, 128, 256, 512, 1024], "icon sizes")
        for (size, rep) in images.sorted(by: { $0.key < $1.key }) {
            XCTAssertTrue(rep.hasAlpha, "\(size) px: no alpha channel")
            let rep = rep.converting(to: .sRGB, renderingIntent: .default) ?? rep
            var corners: [(Int, Int)] = []
            for y in 0..<size {
                for x in 0..<size where (x < 2 || x >= size - 2) && (y < 2 || y >= size - 2) {
                    corners.append((x, y))
                }
            }
            // Points on the canvas edge halfway along each side sit in the transparent padding.
            let mid = size / 2
            let edges = [(0, mid), (size - 1, mid), (mid, 0), (mid, size - 1)]
            for (x, y) in corners + edges {
                let alpha = rep.colorAt(x: x, y: y)?.alphaComponent ?? 1
                XCTAssertEqual(alpha, 0, accuracy: 0.001, "\(size) px: pixel (\(x), \(y)) is not transparent")
            }
            // The tile itself is opaque.
            let tile = rep.colorAt(x: size * 15 / 100, y: mid)?.alphaComponent ?? 0
            XCTAssertGreaterThan(tile, 0.9, "\(size) px: the tile edge is not opaque")
        }
    }

    /// The macOS 26 icon document carries the light and dark appearances and the packaging script
    /// compiles it with actool into Assets.car, named by CFBundleIconName, keeping the .icns.
    func testMacIconDocumentHasLightAndDarkAppearances() throws {
        let doc = try text("Packaging/AppIcon/Halflit.icon/icon.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(doc.utf8)) as? [String: Any])
        let fills = try XCTUnwrap(json["fill-specializations"] as? [[String: Any]])
        XCTAssertNil(json["fill"], "a plain fill would override the dark appearance")
        XCTAssertTrue(fills.contains { $0["appearance"] == nil })
        XCTAssertTrue(fills.contains { $0["appearance"] as? String == "dark" })
        for asset in ["light-mark.png", "dark-mark.png"] {
            let url = Self.repoRoot.appendingPathComponent("Packaging/AppIcon/Halflit.icon/Assets/\(asset)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "missing \(asset)")
            XCTAssertTrue(doc.contains(asset))
        }
        let script = try text("scripts/package-app.sh")
        XCTAssertTrue(script.contains("--app-icon Halflit"))
        XCTAssertTrue(script.contains("\"$CONTENTS/Resources/Assets.car\""))
        XCTAssertTrue(script.contains("plutil -replace CFBundleIconName -string Halflit"))
        let copy = try XCTUnwrap(script.range(of: "cp \"$ICON_BUILD/Assets.car\""))
        let sign = try XCTUnwrap(script.range(of: "codesign --force --sign - --timestamp=none \"$APP\""))
        XCTAssertLessThan(copy.lowerBound, sign.lowerBound)
    }

}
