#!/usr/bin/env bash
# Builds a local, ad-hoc signed Halflit.app from the SwiftPM targets, with SwiftPM only.
#
# Usage: scripts/package-app.sh [output-directory]
#   output-directory defaults to dist/ in the repo and must be inside the repo.
#
# Result:
#   Halflit.app/Contents/Info.plist                 (from Packaging/Halflit-Info.plist)
#   Halflit.app/Contents/PkgInfo
#   Halflit.app/Contents/MacOS/HalflitApp           (CFBundleExecutable, the menu bar app)
#   Halflit.app/Contents/MacOS/halflit              (the command line)
#   Halflit.app/Contents/Resources/Halflit.icns            (the app icon, from Packaging/AppIcon/)
#   Halflit.app/Contents/Resources/Assets.car              (light/dark/tinted icon from Halflit.icon, if actool exists)
#   Halflit.app/Contents/Resources/Halflit_HalflitApp.bundle  (the app's fonts)
#   Halflit.app/Contents/Resources/LICENSES/ and THIRD_PARTY.md  (the font licenses and notices)
#   Halflit.app/Contents/XPCServices/HalflitHelper.xpc/Contents/Info.plist
#                                                   (from Packaging/HalflitHelper-Info.plist)
#   Halflit.app/Contents/XPCServices/HalflitHelper.xpc/Contents/MacOS/HalflitHelper
#
# Signing is ad-hoc ("-"), inside-out: the helper, then the command line, then the app. No
# entitlements and no hardened runtime: an ad-hoc build runs unsandboxed on this Mac only, and none
# of its features needs an entitlement there. Developer ID signing and notarization are not done here.
#
# The script never launches the app, writes only inside the repo (.build/ and the output
# directory) and makes no network calls (the package has no dependencies to fetch).

set -euo pipefail

fail() {
    echo "package-app: $*" >&2
    exit 1
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
[[ -f "$ROOT/Package.swift" ]] || fail "Package.swift not found in $ROOT"

for tool in swift codesign plutil; do
    command -v "$tool" >/dev/null || fail "$tool not found"
done

# Output directory: default dist/, otherwise the argument (relative to the current directory).
# It must resolve to a path inside the repo, so nothing outside the repo is ever written or removed.
OUT_ARG="${1:-$ROOT/dist}"
[[ $# -le 1 ]] || fail "usage: scripts/package-app.sh [output-directory]"
[[ "$OUT_ARG" == /* ]] || OUT_ARG="$(pwd -P)/$OUT_ARG"
case "/$OUT_ARG/" in
    */../*|*/./*) fail "output directory must not contain . or .. components: $OUT_ARG" ;;
esac
case "$OUT_ARG/" in
    "$ROOT"/?*) ;;
    *) fail "output directory must be inside the repo ($ROOT): $OUT_ARG" ;;
esac
mkdir -p "$OUT_ARG"
OUT="$(cd "$OUT_ARG" && pwd -P)"
case "$OUT/" in
    "$ROOT"/?*) ;;
    *) fail "output directory resolves outside the repo: $OUT" ;;
esac
case "$OUT/" in
    "$ROOT/Sources/"*|"$ROOT/Tests/"*|"$ROOT/Packaging/"*|"$ROOT/scripts/"*|"$ROOT/docs/"*|"$ROOT/.git/"*)
        fail "output directory must not be a source folder: $OUT" ;;
esac

APP="$OUT/Halflit.app"
CONTENTS="$APP/Contents"
XPC="$CONTENTS/XPCServices/HalflitHelper.xpc"
APP_PLIST_SRC="$ROOT/Packaging/Halflit-Info.plist"
HELPER_PLIST_SRC="$ROOT/Packaging/HalflitHelper-Info.plist"

[[ -f "$APP_PLIST_SRC" ]] || fail "missing $APP_PLIST_SRC"
[[ -f "$HELPER_PLIST_SRC" ]] || fail "missing $HELPER_PLIST_SRC"
plutil -lint "$APP_PLIST_SRC" >/dev/null || fail "Packaging/Halflit-Info.plist is not a valid plist"
plutil -lint "$HELPER_PLIST_SRC" >/dev/null || fail "Packaging/HalflitHelper-Info.plist is not a valid plist"

# 1. Build the three executables in release.
cd "$ROOT"
for product in HalflitApp HalflitHelper halflit; do
    echo "package-app: swift build -c release --product $product"
    swift build -c release --product "$product"
done
BIN="$(swift build -c release --show-bin-path)"
for product in HalflitApp HalflitHelper halflit; do
    [[ -x "$BIN/$product" ]] || fail "built executable not found: $BIN/$product"
done
FONTS_BUNDLE="Halflit_HalflitApp.bundle"
[[ -d "$BIN/$FONTS_BUNDLE" ]] || fail "built resource bundle not found: $BIN/$FONTS_BUNDLE"

# 2. Lay out the bundle. Only the previous Halflit.app in the output directory is replaced.
if [[ -e "$APP" ]]; then
    [[ "$APP" == "$OUT/Halflit.app" && -d "$APP" ]] || fail "unexpected item at $APP"
    rm -rf "$APP"
fi
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources" "$XPC/Contents/MacOS"

cp "$APP_PLIST_SRC" "$CONTENTS/Info.plist"
ICON_SRC="$ROOT/Packaging/AppIcon/Halflit.icns"
[[ -f "$ICON_SRC" ]] || fail "missing Packaging/AppIcon/Halflit.icns"
cp "$ICON_SRC" "$CONTENTS/Resources/Halflit.icns"

# The macOS 26 icon (light, dark and tinted appearances) is compiled from the Icon Composer file
# with actool, when Xcode command line tools are installed. Assets.car goes next to the .icns, and
# CFBundleIconName names it. Without actool the .icns alone is the icon. The .icns actool writes is
# not used: it only holds small sizes.
ICON_DOC="$ROOT/Packaging/AppIcon/Halflit.icon"
[[ -f "$ICON_DOC/icon.json" ]] || fail "missing Packaging/AppIcon/Halflit.icon/icon.json"
ACTOOL="$(xcrun --find actool 2>/dev/null || true)"
if [[ -n "$ACTOOL" && -x "$ACTOOL" ]]; then
    ICON_BUILD="$ROOT/.build/appicon"
    rm -rf "$ICON_BUILD"
    mkdir -p "$ICON_BUILD"
    echo "package-app: actool Packaging/AppIcon/Halflit.icon"
    "$ACTOOL" "$ICON_DOC" --compile "$ICON_BUILD" --platform macosx --minimum-deployment-target 26.0 \
        --app-icon Halflit --output-partial-info-plist "$ICON_BUILD/partial.plist" >/dev/null \
        || fail "actool could not compile Packaging/AppIcon/Halflit.icon"
    [[ -f "$ICON_BUILD/Assets.car" ]] || fail "actool did not write Assets.car"
    cp "$ICON_BUILD/Assets.car" "$CONTENTS/Resources/Assets.car"
    [[ "$(plutil -extract CFBundleIconName raw -o - "$ICON_BUILD/partial.plist")" == "Halflit" ]]         || fail "actool did not name the icon Halflit"
    plutil -replace CFBundleIconName -string Halflit "$CONTENTS/Info.plist"
else
    echo "package-app: actool not found; using Halflit.icns only"
fi
printf 'APPL????' > "$CONTENTS/PkgInfo"
cp "$BIN/HalflitApp" "$CONTENTS/MacOS/HalflitApp"
cp "$BIN/halflit" "$CONTENTS/MacOS/halflit"
cp -R "$BIN/$FONTS_BUNDLE" "$CONTENTS/Resources/$FONTS_BUNDLE"
cp -R "$ROOT/LICENSES" "$CONTENTS/Resources/LICENSES"
cp "$ROOT/THIRD_PARTY.md" "$CONTENTS/Resources/THIRD_PARTY.md"
cp "$HELPER_PLIST_SRC" "$XPC/Contents/Info.plist"
cp "$BIN/HalflitHelper" "$XPC/Contents/MacOS/HalflitHelper"
chmod 755 "$CONTENTS/MacOS/HalflitApp" "$CONTENTS/MacOS/halflit" "$XPC/Contents/MacOS/HalflitHelper"

# 3. Sign ad-hoc, inside-out: helper, then the command line, then the app.
codesign --force --sign - --timestamp=none "$XPC"
codesign --force --sign - --timestamp=none --identifier com.holyschmittstudios.Halflit.cli "$CONTENTS/MacOS/halflit"
codesign --force --sign - --timestamp=none "$APP"

# 4. Verify the result.
required=(
    "$CONTENTS/Info.plist"
    "$CONTENTS/PkgInfo"
    "$CONTENTS/Resources/Halflit.icns"
    "$CONTENTS/MacOS/HalflitApp"
    "$CONTENTS/MacOS/halflit"
    "$XPC/Contents/Info.plist"
    "$XPC/Contents/MacOS/HalflitHelper"
)
for path in "${required[@]}"; do
    [[ -f "$path" ]] || fail "missing ${path#"$OUT/"}"
done
for path in "$CONTENTS/MacOS/HalflitApp" "$CONTENTS/MacOS/halflit" "$XPC/Contents/MacOS/HalflitHelper"; do
    [[ -x "$path" ]] || fail "not executable: ${path#"$OUT/"}"
done
for font in SpaceGrotesk-SemiBold Geist-Regular Geist-Medium Geist-SemiBold; do
    [[ -n "$(find "$CONTENTS/Resources/$FONTS_BUNDLE" -name "$font.ttf" -print)" ]] || fail "missing font $font.ttf"
done
for license in OFL-Geist.txt OFL-SpaceGrotesk.txt; do
    [[ -f "$CONTENTS/Resources/LICENSES/$license" ]] || fail "missing license LICENSES/$license"
done
[[ -f "$CONTENTS/Resources/THIRD_PARTY.md" ]] || fail "missing THIRD_PARTY.md"
plutil -lint "$CONTENTS/Info.plist" || fail "app Info.plist failed plutil -lint"
plutil -lint "$XPC/Contents/Info.plist" || fail "helper Info.plist failed plutil -lint"

[[ "$(plutil -extract CFBundleIdentifier raw -o - "$CONTENTS/Info.plist")" == "com.holyschmittstudios.Halflit" ]] \
    || fail "app CFBundleIdentifier is wrong"
[[ "$(plutil -extract CFBundleIconFile raw -o - "$CONTENTS/Info.plist")" == "Halflit" ]] \
    || fail "app CFBundleIconFile is wrong"
[[ "$(plutil -extract CFBundleExecutable raw -o - "$CONTENTS/Info.plist")" == "HalflitApp" ]] \
    || fail "app CFBundleExecutable is wrong"
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$XPC/Contents/Info.plist")" == "com.holyschmittstudios.Halflit.Helper" ]] \
    || fail "helper CFBundleIdentifier is wrong"
[[ "$(plutil -extract CFBundlePackageType raw -o - "$XPC/Contents/Info.plist")" == "XPC!" ]] \
    || fail "helper CFBundlePackageType is not XPC!"

codesign --verify --strict "$XPC" || fail "helper signature does not verify"
codesign --verify --strict "$CONTENTS/MacOS/halflit" || fail "command line signature does not verify"
codesign --verify --deep --strict --verbose=2 "$APP" || fail "app signature does not verify"

echo
echo "package-app: built ${APP#"$ROOT/"}"
(cd "$OUT" && find Halflit.app -print | LC_ALL=C sort)
echo
echo "package-app: ad-hoc signed for this Mac only. Not notarized. Not launched."
