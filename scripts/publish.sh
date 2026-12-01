#!/usr/bin/env bash
# Publish a release that scripts/release.sh built and notarized:
#   1. GitHub release with the zip
#   2. Sparkle feed (site/appcast.xml), signed with the EdDSA key in the keychain
#   3. Website deploy, which serves the feed
#   4. Homebrew cask bump in pedrosousa13/homebrew-tap, so `brew upgrade` works
#
# Usage: scripts/release.sh && scripts/publish.sh release-notes.md
#
# Needs: gh (logged in), npx wrangler (logged in), and Sparkle's sign_update.
# The Sparkle tools are downloaded once into .build/sparkle-tools.

set -euo pipefail
cd "$(dirname "$0")/.."

NOTES="${1:?usage: scripts/publish.sh release-notes.md}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist)"
ZIP="Barista-${VERSION}-arm64-mac.zip"
REPO="pedrosousa13/barista"
TAP="pedrosousa13/homebrew-tap"
URL="https://github.com/${REPO}/releases/download/v${VERSION}/${ZIP}"
SPARKLE_VERSION="2.10.1"
TOOLS=".build/sparkle-tools"

[ -f "$ZIP" ] || { echo "No $ZIP. Run scripts/release.sh first." >&2; exit 1; }

if [ ! -x "$TOOLS/bin/sign_update" ]; then
  echo "==> Fetching Sparkle $SPARKLE_VERSION tools"
  mkdir -p "$TOOLS"
  curl -fsSL "https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz" \
    | tar -xJ -C "$TOOLS" bin
fi

echo "==> Signing $ZIP for Sparkle"
# Prints: sparkle:edSignature="..." length="..."
SIGNED="$("$TOOLS/bin/sign_update" --account barista "$ZIP")"
SIGNATURE="$(sed -E 's/.*edSignature="([^"]+)".*/\1/' <<<"$SIGNED")"
LENGTH="$(sed -E 's/.*length="([0-9]+)".*/\1/' <<<"$SIGNED")"

echo "==> GitHub release v$VERSION"
gh release create "v${VERSION}" "$ZIP" -R "$REPO" --title "Barista ${VERSION}" --notes-file "$NOTES"

echo "==> Sparkle feed"
python3 scripts/appcast.py "$VERSION" "$BUILD" "$URL" "$SIGNATURE" "$LENGTH" \
  "https://github.com/${REPO}/releases/tag/v${VERSION}"

echo "==> Website (serves the feed)"
npx --yes wrangler@4 deploy

echo "==> Homebrew cask"
SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
perl -pi -e "s/version \"[^\"]+\"/version \"${VERSION}\"/; s/sha256 \"[0-9a-f]+\"/sha256 \"${SHA}\"/" packaging/barista.rb
TAPDIR="$(mktemp -d)"
gh repo clone "$TAP" "$TAPDIR" -- -q
cp packaging/barista.rb "$TAPDIR/Casks/barista.rb"
git -C "$TAPDIR" commit -qam "barista ${VERSION}"
git -C "$TAPDIR" push -q

git add site/appcast.xml packaging/barista.rb
git commit -qm "Publish ${VERSION}: Sparkle feed and cask"
git push -q

echo
echo "Published Barista ${VERSION}: GitHub release, Sparkle feed, website, Homebrew cask."
