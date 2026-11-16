#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
if [ "$#" -gt 1 ]; then
    printf 'Usage: %s [arm64|x86_64|universal]\n' "$0" >&2
    exit 1
fi
case "${1:-arm64}" in
    arm64) ARCHITECTURES=(arm64) ;;
    x86_64) ARCHITECTURES=(x86_64) ;;
    universal) ARCHITECTURES=(arm64 x86_64) ;;
    *) printf 'Usage: %s [arm64|x86_64|universal]\n' "$0" >&2; exit 1 ;;
esac
mkdir -p "$PROJECT_DIR/.build" "$PROJECT_DIR/dist"
RELEASE_SOURCE_DIR="$(mktemp -d "$PROJECT_DIR/.build/mori-release.XXXXXX")"
STAGING_DIR=""
cleanup() {
    rm -rf "$RELEASE_SOURCE_DIR"
    if [ -n "$STAGING_DIR" ]; then rm -rf "$STAGING_DIR"; fi
}
trap cleanup EXIT
python3 "$PROJECT_DIR/scripts/prepare-release.py" "$PROJECT_DIR" "$RELEASE_SOURCE_DIR"
mkdir -p "$PROJECT_DIR/.build/release-metadata"
cp "$RELEASE_SOURCE_DIR/release-protection.json" "$PROJECT_DIR/.build/release-metadata/protection.json"
BINARIES=()
for ARCH in "${ARCHITECTURES[@]}"; do
    BUILD_OPTIONS=(--package-path "$RELEASE_SOURCE_DIR" --product Mori -c release --disable-sandbox --disable-index-store
        --triple "$ARCH-apple-macosx" --scratch-path "$PROJECT_DIR/.build/package-$ARCH"
        -Xswiftc -gnone -Xswiftc -file-prefix-map -Xswiftc "$PROJECT_DIR=/Mori")
    swift build "${BUILD_OPTIONS[@]}"
    BIN_DIR="$(swift build "${BUILD_OPTIONS[@]}" --show-bin-path)"
    BINARIES+=("$BIN_DIR/Mori")
done
APP_DIR="$PROJECT_DIR/dist/Mori.app"
STAGING_DIR="$(mktemp -d "$PROJECT_DIR/dist/.mori-build.XXXXXX")"
STAGED_APP="$STAGING_DIR/Mori.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
if [ "${#BINARIES[@]}" -eq 1 ]; then
    cp "${BINARIES[0]}" "$STAGED_APP/Contents/MacOS/Mori"
else
    lipo -create "${BINARIES[@]}" -output "$STAGED_APP/Contents/MacOS/Mori"
fi
for ARCH in "${ARCHITECTURES[@]}"; do
    lipo "$STAGED_APP/Contents/MacOS/Mori" -verify_arch "$ARCH"
done
cp packaging/Info.plist "$STAGED_APP/Contents/Info.plist"
swiftc scripts/make-icon.swift -o "$PROJECT_DIR/.build/mori-icon-builder"
"$PROJECT_DIR/.build/mori-icon-builder" "$PROJECT_DIR/.build/Mori.iconset"
iconutil -c icns "$PROJECT_DIR/.build/Mori.iconset" -o "$STAGED_APP/Contents/Resources/MoriSafe.icns"
cp "$PROJECT_DIR/.build/Mori.iconset/icon_256x256@2x.png" "$STAGED_APP/Contents/Resources/MoriMascot.png"
cp "$PROJECT_DIR/.build/Mori.iconset/icon_512x512@2x.png" "$PROJECT_DIR/dist/mori-icon-preview.png"
chmod 755 "$STAGED_APP/Contents/MacOS/Mori"
# Keep runtime metadata and required external symbols. Do not use strip -T/-s.
xcrun strip -S -x "$STAGED_APP/Contents/MacOS/Mori"
codesign --force --options runtime --sign - "$STAGED_APP"
codesign --verify --deep --strict "$STAGED_APP"
python3 "$PROJECT_DIR/scripts/verify-release.py" "$STAGED_APP"
if [ -e "$APP_DIR" ]; then
    mv "$APP_DIR" "$STAGING_DIR/previous.app"
fi
if ! mv "$STAGED_APP" "$APP_DIR"; then
    if [ -e "$STAGING_DIR/previous.app" ]; then
        mv "$STAGING_DIR/previous.app" "$APP_DIR"
    fi
    exit 1
fi
printf 'Built: %s\n' "$APP_DIR"
