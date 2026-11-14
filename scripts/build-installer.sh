#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
if [ "$#" -gt 1 ]; then
    printf 'Usage: %s [arm64|x86_64|universal]\n' "$0" >&2
    exit 1
fi
if [ "$#" -eq 0 ]; then
    ARCHITECTURE=arm64
else
    ARCHITECTURE="$1"
fi
case "$ARCHITECTURE" in
    arm64|x86_64|universal) ;;
    *) printf 'Usage: %s [arm64|x86_64|universal]\n' "$0" >&2; exit 1 ;;
esac

bash "$PROJECT_DIR/scripts/build-app.sh" "$ARCHITECTURE"
APP_DIR="$PROJECT_DIR/dist/Account Guardian.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")"
ARTIFACT_NAME="Account-Guardian-$VERSION-$ARCHITECTURE"
STAGING_DIR="$(mktemp -d "$PROJECT_DIR/dist/.guardian-installer.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT

DMG_ROOT="$STAGING_DIR/volume"
PAYLOAD_ROOT="$STAGING_DIR/payload"
mkdir -p "$DMG_ROOT" "$PAYLOAD_ROOT"
ditto "$APP_DIR" "$DMG_ROOT/Account Guardian.app"
ln -s /Applications "$DMG_ROOT/Applications"
cp "$PROJECT_DIR/packaging/Install.txt" "$DMG_ROOT/安装说明 Installation.txt"
cp "$APP_DIR/Contents/Resources/GuardianSafe.icns" "$DMG_ROOT/.VolumeIcon.icns"

hdiutil create -volname "Account Guardian $VERSION" -srcfolder "$DMG_ROOT" \
    -format UDZO -imagekey zlib-level=9 -fs HFS+ "$STAGING_DIR/$ARTIFACT_NAME.dmg"

ditto "$APP_DIR" "$PAYLOAD_ROOT/Account Guardian.app"
COMPONENT_PLIST="$STAGING_DIR/components.plist"
pkgbuild --analyze --root "$PAYLOAD_ROOT" "$COMPONENT_PLIST"
# Always install into /Applications instead of relocating a workspace or mounted-volume copy.
if /usr/libexec/PlistBuddy -c 'Print :0:BundleIsRelocatable' "$COMPONENT_PLIST" >/dev/null 2>&1; then
    /usr/libexec/PlistBuddy -c 'Set :0:BundleIsRelocatable false' "$COMPONENT_PLIST"
else
    /usr/libexec/PlistBuddy -c 'Add :0:BundleIsRelocatable bool false' "$COMPONENT_PLIST"
fi
pkgbuild --root "$PAYLOAD_ROOT" --component-plist "$COMPONENT_PLIST" \
    --identifier dev.local.agent-account-guardian.installer --version "$VERSION" \
    --install-location /Applications --ownership recommended "$STAGING_DIR/$ARTIFACT_NAME.pkg"

mv "$STAGING_DIR/$ARTIFACT_NAME.dmg" "$PROJECT_DIR/dist/$ARTIFACT_NAME.dmg"
mv "$STAGING_DIR/$ARTIFACT_NAME.pkg" "$PROJECT_DIR/dist/$ARTIFACT_NAME.pkg"
(
    cd "$PROJECT_DIR/dist"
    shasum -a 256 "$ARTIFACT_NAME.dmg" "$ARTIFACT_NAME.pkg" > "$ARTIFACT_NAME.SHA256SUMS"
)
printf 'Disk image: %s\n' "$PROJECT_DIR/dist/$ARTIFACT_NAME.dmg"
printf 'Installer: %s\n' "$PROJECT_DIR/dist/$ARTIFACT_NAME.pkg"
printf 'Checksums: %s\n' "$PROJECT_DIR/dist/$ARTIFACT_NAME.SHA256SUMS"
printf 'Signing: ad-hoc app signature; unsigned installer; not notarized.\n'
