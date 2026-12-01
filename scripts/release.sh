#!/usr/bin/env bash
# Build, sign, notarize, and staple Barista.app into a distributable zip.
#
# Usage:
#   scripts/release.sh sign-only   # build + sign + verify (no Apple round trip)
#   scripts/release.sh             # full: sign + notarize + staple + zip
#
# One-time notarization setup (stores an app-specific password in the keychain):
#   xcrun notarytool store-credentials barista-notary \
#     --apple-id "you@example.com" --team-id YOURTEAMID --password "app-specific-pw"
#
# Overridable via env: BARISTA_SIGN_IDENTITY, BARISTA_NOTARY_PROFILE.

set -euo pipefail
cd "$(dirname "$0")/.."

MODE="${1:-full}"
APP="Barista.app"
# Default: the first "Developer ID Application" identity in the keychain, by
# SHA-1 hash, so duplicate certificates with the same name still resolve.
IDENTITY="${BARISTA_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')}"
[ -n "$IDENTITY" ] || { echo "No Developer ID Application identity found" >&2; exit 1; }
PROFILE="${BARISTA_NOTARY_PROFILE:-barista-notary}"
ENTITLEMENTS="assets/entitlements.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
ZIP="Barista-${VERSION}-arm64-mac.zip"

echo "==> Building release bundle ($VERSION)"
make app >/dev/null

echo "==> Signing with hardened runtime"
# Sparkle's helpers first (in the order Sparkle's docs list them), then the
# framework, then the app's binary, then the bundle.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE/XPCServices/Installer.xpc"
codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "$IDENTITY" "$SPARKLE/XPCServices/Downloader.xpc"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE/Autoupdate"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE/Updater.app"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --options runtime --timestamp \
  --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP/Contents/MacOS/barista"
codesign --force --options runtime --timestamp \
  --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Zipping"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [ "$MODE" = "sign-only" ]; then
  echo "==> sign-only: skipping notarization"
  # Signed but not notarized: Gatekeeper will still reject on first open. This
  # mode is for verifying the signing step, not for distribution.
  codesign -dvv "$APP" 2>&1 | grep -E "Authority|TeamIdentifier|Runtime" || true
  echo "signed: $ZIP  (NOT notarized)"
  exit 0
fi

echo "==> Notarizing (this waits for Apple)"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait

echo "==> Stapling and re-zipping"
xcrun stapler staple "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Verifying"
xcrun stapler validate "$APP"
spctl --assess --type exec --verbose=2 "$APP"

echo
echo "artifact: $ZIP"
echo "version:  $VERSION"
echo "sha256:   $(shasum -a 256 "$ZIP" | awk '{print $1}')"
echo
echo "Next: gh release create v${VERSION} ${ZIP} --title \"Barista ${VERSION}\" --notes ..."
echo "Then update the sha256 and version in Casks/barista.rb in pedrosousa13/homebrew-tap."
