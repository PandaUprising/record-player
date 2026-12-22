#!/bin/bash
# Builds Record Player for Mac, signs it ad-hoc and packages a drag-to-install .dmg.
# Run from anywhere: ./scripts/build_mac.sh [version]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${1:-$(tr -d '[:space:]' < VERSION)}"
BUILD_NUMBER="${GITHUB_RUN_NUMBER:-1}"
DIST="$ROOT/dist"
DERIVED="$ROOT/build/mac"
STAGE="$ROOT/build/dmg/RecordPlayer"
DMG="$DIST/RecordPlayer-Mac-${VERSION}.dmg"

rm -rf "$DERIVED" "$ROOT/build/dmg"
mkdir -p "$DIST"
rm -f "$DMG"

xcodebuild \
    -project RecordPlayer.xcodeproj \
    -scheme RecordPlayerMac \
    -configuration Release \
    -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED" \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
    build

BUILT_APP="$DERIVED/Build/Products/Release/RecordPlayerMac.app"
if [ ! -d "$BUILT_APP" ]; then
    echo "error: RecordPlayerMac.app was not built at $BUILT_APP" >&2
    exit 1
fi

mkdir -p "$STAGE"
cp -R "$BUILT_APP" "$STAGE/RecordPlayer.app"
ln -s /Applications "$STAGE/Applications"

cat > "$STAGE/README.txt" <<'NOTE'
Record Player — a turntable remote for Spotify, for Mac and iPhone.

Drag RecordPlayer.app to your Applications folder, then open it.

The build is not signed with an Apple developer certificate, so Gatekeeper
will ask you to confirm the first launch: right-click the app and choose Open,
or run:  xattr -dr com.apple.quarantine /Applications/RecordPlayer.app

Requires macOS 14 or later. Sound keeps coming from the Spotify app.
NOTE

hdiutil create -volname "Record Player" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
echo "Built $DMG"
