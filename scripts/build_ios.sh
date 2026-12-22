#!/bin/bash
# Builds an unsigned Record Player .ipa for iPhone (arm64).
# Run from anywhere: ./scripts/build_ios.sh [version]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${1:-$(tr -d '[:space:]' < VERSION)}"
BUILD_NUMBER="${GITHUB_RUN_NUMBER:-1}"
DIST="$ROOT/dist"
DERIVED="$ROOT/build/ios"
IPA="$DIST/RecordPlayer-${VERSION}-unsigned.ipa"

rm -rf "$DERIVED"
mkdir -p "$DIST"
rm -f "$IPA"

xcodebuild \
    -project RecordPlayer.xcodeproj \
    -scheme RecordPlayer \
    -configuration Release \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
    build

APP="$DERIVED/Build/Products/Release-iphoneos/RecordPlayer.app"
if [ ! -d "$APP" ]; then
    echo "error: RecordPlayer.app was not built at $APP" >&2
    exit 1
fi

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/recordplayer-ipa.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/RecordPlayer.app"
(cd "$STAGE" && /usr/bin/zip -qry "$IPA" Payload)

echo "Built $IPA"
