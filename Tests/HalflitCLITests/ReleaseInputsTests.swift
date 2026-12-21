import Foundation
import XCTest

/// Checks the release inputs (scripts/release.sh and the app entitlements) without running
/// anything: no build, codesign, hdiutil or notarytool. Read-only.
final class ReleaseInputsTests: XCTestCase {
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func text(_ relativePath: String) throws -> String {
        try String(contentsOf: Self.repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// Script lines that are not comments.
    func codeLines(_ relativePath: String) throws -> [String] {
        try text(relativePath).split(separator: "\n").map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
    }

    func testReleaseScriptBuildsWithPackageAppFirst() throws {
        let script = try text("scripts/release.sh")
        XCTAssertTrue(script.hasPrefix("#!/usr/bin/env bash\n"))
        XCTAssertTrue(script.contains("set -euo pipefail"))
        XCTAssertTrue(script.contains("${BASH_SOURCE[0]}"))
        let build = try XCTUnwrap(script.range(of: "\"$SCRIPT_DIR/package-app.sh\""))
        let firstSign = try XCTUnwrap(script.range(of: "codesign --force --sign \"$IDENTITY\""))
        XCTAssertLessThan(build.lowerBound, firstSign.lowerBound)
    }

    func testSigningNeedsTheIdentityVariableAndHasNoDefault() throws {
        let script = try text("scripts/release.sh")
        XCTAssertTrue(script.contains("IDENTITY=\"${HALFLIT_SIGN_IDENTITY:-}\""))
        XCTAssertFalse(script.contains("${HALFLIT_SIGN_IDENTITY:-D"), "the identity must have no default")
        let skip = try XCTUnwrap(script.range(of: "if [[ -z \"$IDENTITY\" ]]; then"))
        let skipped = try XCTUnwrap(script.range(of: "signing skipped"))
        let firstSign = try XCTUnwrap(script.range(of: "codesign --force --sign \"$IDENTITY\""))
        XCTAssertLessThan(skip.lowerBound, skipped.lowerBound)
        XCTAssertLessThan(skipped.lowerBound, firstSign.lowerBound)
    }

    func testReleaseScriptSignsInsideOutWithHardenedRuntimeAndTimestamp() throws {
        let script = try text("scripts/release.sh")
        let helper = try XCTUnwrap(script.range(of: "codesign --force --sign \"$IDENTITY\" --options runtime --timestamp \"$XPC\""))
        let cli = try XCTUnwrap(script.range(of: "--identifier com.holyschmittstudios.Halflit.cli \"$CONTENTS/MacOS/halflit\""))
        let app = try XCTUnwrap(script.range(of: "--entitlements \"$ENTITLEMENTS\" \"$APP\""))
        XCTAssertLessThan(helper.lowerBound, cli.lowerBound)
        XCTAssertLessThan(cli.lowerBound, app.lowerBound)
        XCTAssertTrue(script.contains("codesign --verify --deep --strict"))
        XCTAssertFalse(script.contains("--timestamp=none"))
    }

    func testReleaseScriptMakesNotarizesAndStaplesTheDMG() throws {
        let script = try text("scripts/release.sh")
        XCTAssertTrue(script.contains("NOTARY_PROFILE=\"halflit-notary\""))
        XCTAssertTrue(script.contains("DMG=\"$OUT/Halflit-$VERSION.dmg\""))
        let dmg = try XCTUnwrap(script.range(of: "hdiutil create"))
        let submit = try XCTUnwrap(script.range(of: "xcrun notarytool submit \"$DMG\" --keychain-profile \"$NOTARY_PROFILE\" --wait"))
        let staple = try XCTUnwrap(script.range(of: "xcrun stapler staple \"$DMG\""))
        let sha = try XCTUnwrap(script.range(of: "shasum -a 256 \"$DMG\""))
        XCTAssertLessThan(dmg.lowerBound, submit.lowerBound)
        XCTAssertLessThan(submit.lowerBound, staple.lowerBound)
        XCTAssertLessThan(staple.lowerBound, sha.lowerBound)
    }

    func testReleaseScriptHasNoCredentialsAndPublishesNothing() throws {
        for line in try codeLines("scripts/release.sh") {
            let lower = line.lowercased()
            for word in ["password", "token", "secret", "--apple-id", "--team-id", "--key-id", "--issuer",
                         "store-credentials", "security ", "read ", "set -x", "xtrace"] {
                XCTAssertFalse(lower.contains(word), "release.sh line uses \(word): \(line)")
            }
            for word in ["git ", "gh ", "curl", "wget", "scp ", "rsync", "brew ", "open ", "sudo", "~/", "/Users/"] {
                XCTAssertFalse(line.contains(word), "release.sh line uses \(word): \(line)")
            }
        }
    }

    func testReleaseScriptDoesNotPointAtACask() throws {
        XCTAssertFalse(try text("scripts/release.sh").contains("halflit.rb"))
    }

    func testAppEntitlementsAreOnlyWhatTheAppUses() throws {
        let data = try Data(contentsOf: Self.repoRoot.appendingPathComponent("Packaging/Halflit.entitlements"))
        let value = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        let entitlements = try XCTUnwrap(value as? [String: Bool])
        XCTAssertEqual(entitlements, [
            "com.apple.security.automation.apple-events": true,
            "com.apple.security.personal-information.location": true
        ])
    }

    func testReleaseFilesArePublicSafe() throws {
        for path in ["scripts/release.sh", "Packaging/Halflit.entitlements"] {
            let content = try text(path)
            XCTAssertFalse(content.contains("/Users/"), "\(path) has a home path")
            let emails = content.matches(of: /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/).map { String($0.output) }
            XCTAssertTrue(emails.allSatisfy { $0 == "help@holyschmittstudios.dev" }, "\(path) has another email: \(emails)")
        }
    }
}
