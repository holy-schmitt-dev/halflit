#!/usr/bin/env bash
# Builds a Halflit release DMG: Developer ID signing, notarization and stapling.
#
# Usage: HALFLIT_SIGN_IDENTITY="Developer ID Application: <name> (<team ID>)" scripts/release.sh
#
# 1. Builds dist/Halflit.app with scripts/package-app.sh (ad-hoc signed).
# 2. Only when HALFLIT_SIGN_IDENTITY is set (there is no default):
#    - re-signs inside-out (helper, command line, app) with hardened runtime and a secure timestamp,
#      using Packaging/Halflit.entitlements for the app only,
#    - makes dist/Halflit-<version>.dmg with hdiutil and signs it,
#    - submits it with xcrun notarytool using the keychain profile "halflit-notary" and waits,
#    - staples the ticket with xcrun stapler,
#    - prints the DMG path and its sha256.
#    Without HALFLIT_SIGN_IDENTITY it stops after the ad-hoc build and says signing was skipped.
#
# Credentials: the signing identity lives in the login keychain and the notary credentials in the
# keychain profile "halflit-notary", which the maintainer creates once on their own Mac with
# `xcrun notarytool store-credentials`. This script never reads, stores, prints or asks for a
# password, and never turns on shell tracing. It uploads nothing except the notarization
# submission to Apple, and never creates a tag or a GitHub release, and never pushes.
#
# UNVERIFIED ON HARDWARE: hardened-runtime signing of the helper and notarization are spike S8.

set -euo pipefail

fail() {
    echo "release: $*" >&2
    exit 1
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
[[ -f "$ROOT/Package.swift" ]] || fail "Package.swift not found in $ROOT"
[[ $# -eq 0 ]] || fail "usage: HALFLIT_SIGN_IDENTITY=\"Developer ID Application: ...\" scripts/release.sh"

NOTARY_PROFILE="halflit-notary"
OUT="$ROOT/dist"
APP="$OUT/Halflit.app"
CONTENTS="$APP/Contents"
XPC="$CONTENTS/XPCServices/HalflitHelper.xpc"
ENTITLEMENTS="$ROOT/Packaging/Halflit.entitlements"

# 1. Ad-hoc build.
"$SCRIPT_DIR/package-app.sh" "$OUT"
[[ -d "$APP" ]] || fail "package-app.sh did not produce $APP"

IDENTITY="${HALFLIT_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
    echo
    echo "release: signing skipped (HALFLIT_SIGN_IDENTITY is not set)."
    echo "release: dist/Halflit.app is ad-hoc signed only. No DMG was made and nothing was notarized."
    exit 0
fi
[[ "$IDENTITY" == "Developer ID Application:"* ]] \
    || fail "HALFLIT_SIGN_IDENTITY must name a \"Developer ID Application: ...\" identity"

for tool in codesign ditto hdiutil xcrun shasum plutil; do
    command -v "$tool" >/dev/null || fail "$tool not found"
done
[[ -f "$ENTITLEMENTS" ]] || fail "missing Packaging/Halflit.entitlements"
plutil -lint "$ENTITLEMENTS" >/dev/null || fail "Packaging/Halflit.entitlements is not a valid plist"

VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$CONTENTS/Info.plist")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "unexpected app version: $VERSION"
DMG="$OUT/Halflit-$VERSION.dmg"
STAGE="$OUT/dmg-stage"

# 2. Developer ID signing, inside-out, hardened runtime and secure timestamp.
echo "release: signing with the Developer ID identity from HALFLIT_SIGN_IDENTITY"
codesign --force --sign "$IDENTITY" --options runtime --timestamp "$XPC"
codesign --force --sign "$IDENTITY" --options runtime --timestamp \
    --identifier com.holyschmittstudios.Halflit.cli "$CONTENTS/MacOS/halflit"
codesign --force --sign "$IDENTITY" --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP" || fail "app signature does not verify"

# 3. DMG with the app and a link to /Applications. Only our own staging folder and DMG are replaced.
if [[ -e "$STAGE" ]]; then
    [[ -d "$STAGE" ]] || fail "unexpected item at $STAGE"
    rm -rf "$STAGE"
fi
if [[ -e "$DMG" ]]; then
    [[ -f "$DMG" ]] || fail "unexpected item at $DMG"
    rm -f "$DMG"
fi
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Halflit.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Halflit" -srcfolder "$STAGE" -format UDZO -fs HFS+ "$DMG"
rm -rf "$STAGE"
codesign --force --sign "$IDENTITY" --timestamp "$DMG"

# 4. Notarize with the stored keychain profile, then staple.
echo "release: submitting to Apple notarization with keychain profile $NOTARY_PROFILE"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG" || fail "stapled ticket does not validate"

# 5. Result.
SHA256="$(shasum -a 256 "$DMG" | cut -d ' ' -f 1)"
echo
echo "release: ${DMG#"$ROOT/"}"
echo "release: sha256 $SHA256"
echo "release: not uploaded, not tagged."
