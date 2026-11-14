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
BINARIES=()
for ARCH in "${ARCHITECTURES[@]}"; do
    BUILD_OPTIONS=(-c release --disable-sandbox --disable-index-store
        --triple "$ARCH-apple-macosx" --scratch-path "$PROJECT_DIR/.build/package-$ARCH")
    swift build "${BUILD_OPTIONS[@]}"
    BIN_DIR="$(swift build "${BUILD_OPTIONS[@]}" --show-bin-path)"
    BINARIES+=("$BIN_DIR/AccountGuardian")
done
APP_DIR="$PROJECT_DIR/dist/Account Guardian.app"
mkdir -p "$PROJECT_DIR/dist"
STAGING_DIR="$(mktemp -d "$PROJECT_DIR/dist/.guardian-build.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT
STAGED_APP="$STAGING_DIR/Account Guardian.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
if [ "${#BINARIES[@]}" -eq 1 ]; then
    cp "${BINARIES[0]}" "$STAGED_APP/Contents/MacOS/AccountGuardian"
else
    lipo -create "${BINARIES[@]}" -output "$STAGED_APP/Contents/MacOS/AccountGuardian"
fi
lipo -verify_arch "${ARCHITECTURES[@]}" "$STAGED_APP/Contents/MacOS/AccountGuardian"
cp packaging/Info.plist "$STAGED_APP/Contents/Info.plist"
swiftc scripts/make-icon.swift -o "$PROJECT_DIR/.build/guardian-icon-builder"
"$PROJECT_DIR/.build/guardian-icon-builder" "$PROJECT_DIR/.build/Guardian.iconset"
iconutil -c icns "$PROJECT_DIR/.build/Guardian.iconset" -o "$STAGED_APP/Contents/Resources/GuardianSafe.icns"
cp "$PROJECT_DIR/.build/Guardian.iconset/icon_256x256@2x.png" "$STAGED_APP/Contents/Resources/GuardianMascot.png"
cp "$PROJECT_DIR/.build/Guardian.iconset/icon_512x512@2x.png" "$PROJECT_DIR/dist/guardian-icon-preview.png"
chmod 755 "$STAGED_APP/Contents/MacOS/AccountGuardian"
codesign --force --deep --sign - "$STAGED_APP"
codesign --verify --deep --strict "$STAGED_APP"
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
