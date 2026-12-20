#!/usr/bin/env bash
# Builds KeyRouter.app in ./build.
#   ./build-app.sh            # build only
#   ./build-app.sh install    # build, copy to /Applications, relaunch
#   ./build-app.sh release    # build with a secure timestamp, notarize, staple, and zip for a GitHub release
#
# Release mode needs a notarytool keychain profile (once):
#   xcrun notarytool store-credentials KeyRouter --apple-id you@example.com --team-id TEAMID
# It uses the profile named "KeyRouter"; set NOTARY_PROFILE to use another.
#
# The app carries a root helper (a launchd daemon) that only accepts the KeyRouter app signed by the same
# Team ID, so the app must be signed with a real developer identity, not ad-hoc. By default the first
# "Developer ID Application" identity is used, then the first "Apple Development" one, unless
# .signing-identity names one (see below). To choose for one build:
#   SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" ./build-app.sh
# A stable identity also keeps the Accessibility permission across rebuilds.
set -euo pipefail
cd "$(dirname "$0")"

# A pinned identity, kept out of git: echo "Developer ID Application: Name (TEAMID)" > .signing-identity
# Pinning keeps the signature, and with it the macOS permissions, the same on every build.
if [[ -z "${SIGN_IDENTITY:-}" && -f .signing-identity ]]; then
    SIGN_IDENTITY=$(head -1 .signing-identity)
    if ! security find-identity -v -p codesigning | grep -qF "\"$SIGN_IDENTITY\""; then
        echo "error: the identity in .signing-identity is not in your keychain (missing or expired):" >&2
        echo "  $SIGN_IDENTITY" >&2
        echo "Signing with another identity would reset KeyRouter's permissions, so stopping here." >&2
        exit 1
    fi
fi
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    ids=$(security find-identity -v -p codesigning)
    SIGN_IDENTITY=$(sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' <<<"$ids" | head -1)
    [[ -n "$SIGN_IDENTITY" ]] || SIGN_IDENTITY=$(sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' <<<"$ids" | head -1)
fi
if [[ -z "${SIGN_IDENTITY:-}" || "$SIGN_IDENTITY" == "-" ]]; then
    echo "error: no developer signing identity found. The helper refuses ad-hoc signed callers." >&2
    echo "Create one in Xcode (Settings > Accounts > Manage Certificates) or set SIGN_IDENTITY." >&2
    exit 1
fi
echo "Signing with: $SIGN_IDENTITY"

swift build -c release
BIN="$(swift build -c release --show-bin-path)"

APP="build/KeyRouter.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons"
cp "$BIN/KeyRouter" "$APP/Contents/MacOS/KeyRouter"
cp "$BIN/KeyRouterHelper" "$APP/Contents/MacOS/KeyRouterHelper"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/LaunchDaemons/*.plist "$APP/Contents/Library/LaunchDaemons/"

# Sign the helper first (with its own identifier), then the app around it.
# Notarization needs a secure timestamp. Local builds skip it: it needs the network and is slower.
MODE="${1:-}"
if [[ "$MODE" == "release" ]]; then TS="--timestamp"; else TS="--timestamp=none"; fi
codesign --force --options runtime $TS --identifier com.omnilabs.KeyRouter.helper \
    --sign "$SIGN_IDENTITY" "$APP/Contents/MacOS/KeyRouterHelper"
codesign --force --options runtime $TS --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict --verbose=1 "$APP"
echo "Built $APP"

if [[ "$MODE" == "release" ]]; then
    VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
    ZIP="build/KeyRouter-$VERSION.zip"
    PROFILE="${NOTARY_PROFILE:-KeyRouter}"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    echo "Submitting $ZIP to Apple for notarization (usually a few minutes)…"
    xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
    # Attach the ticket so Gatekeeper can check it offline, then zip the stapled app.
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose=2 "$APP"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    shasum -a 256 "$ZIP"
    echo "Release build ready: $ZIP"
elif [[ "$MODE" == "install" ]]; then
    pkill -x KeyRouter 2>/dev/null && sleep 1 || true
    rm -rf /Applications/KeyRouter.app
    cp -R "$APP" /Applications/
    open /Applications/KeyRouter.app
    echo "Installed and launched /Applications/KeyRouter.app"
else
    echo "Install it with: ./build-app.sh install"
fi
