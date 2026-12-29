#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PACKAGING_DIR="${ROOT_DIR}/Packaging"
DIST_DIR="${ROOT_DIR}/dist"
BUILD_DIR="${TMPDIR:-/tmp}/bezelane-release-build"
STAGE_DIR="${TMPDIR:-/tmp}/bezelane-dmg-stage"
RW_DMG="${TMPDIR:-/tmp}/Bezelane-rw.dmg"
OUT_DMG="${DIST_DIR}/Bezelane.dmg"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
VOLUME_NAME="Bezelane"

cleanup() {
    if [[ -n "${MOUNT_POINT:-}" && -d "${MOUNT_POINT}" ]]; then
        hdiutil detach "${MOUNT_POINT}" -quiet || hdiutil detach "${MOUNT_POINT}" -force -quiet || true
    fi
    rm -rf "${STAGE_DIR}" "${RW_DMG}"
}
trap cleanup EXIT

echo "==> Building Release Universal Bezelane.app..."
rm -rf "${BUILD_DIR}"
xcodebuild \
    -project "${ROOT_DIR}/Bezelane.xcodeproj" \
    -scheme Bezelane \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -derivedDataPath "${BUILD_DIR}" \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    clean build

APP_PATH="${BUILD_DIR}/Build/Products/Release/Bezelane.app"
if [[ ! -d "${APP_PATH}" ]]; then
    echo "Error: Bezelane.app not found at ${APP_PATH}" >&2
    exit 1
fi

echo "==> Code signing Bezelane.app (identity: ${SIGN_IDENTITY})..."
codesign --force --deep --options runtime \
    --entitlements "${ROOT_DIR}/Bezelane/Bezelane.entitlements" \
    --sign "${SIGN_IDENTITY}" \
    "${APP_PATH}"

codesign --verify --deep --strict --verbose=2 "${APP_PATH}"

mkdir -p "${DIST_DIR}"
rm -f "${OUT_DMG}" "${OUT_DMG}.sha256"

if command -v dmgbuild >/dev/null 2>&1; then
    echo "==> Packaging DMG with dmgbuild..."
    (cd "${ROOT_DIR}" && dmgbuild -s "${PACKAGING_DIR}/dmg.py" -Dapp="${APP_PATH}" "${VOLUME_NAME}" "${OUT_DMG}")
else
    echo "==> Packaging DMG with native macOS tools (hdiutil/tiffutil/SetFile)..."
    rm -rf "${STAGE_DIR}" "${RW_DMG}"
    mkdir -p "${STAGE_DIR}/.background"

    ditto "${APP_PATH}" "${STAGE_DIR}/Bezelane.app"
    ln -s /Applications "${STAGE_DIR}/Applications"

    # Build multi-representation HiDPI TIFF from Background.png + Background@2x.png
    tiffutil -cathidpicheck \
        "${PACKAGING_DIR}/Background.png" \
        "${PACKAGING_DIR}/Background@2x.png" \
        -out "${STAGE_DIR}/.background/background.tiff"

    # Create read-write HFS+ DMG with generous headroom, then mount to configure Finder view
    hdiutil create \
        -volname "${VOLUME_NAME}" \
        -srcfolder "${STAGE_DIR}" \
        -fs HFS+ \
        -fsargs "-c c=64,a=16,e=16" \
        -format UDRW \
        -size 64m \
        "${RW_DMG}" >/dev/null

    MOUNT_POINT="/Volumes/${VOLUME_NAME}"
    if [[ -d "${MOUNT_POINT}" ]]; then
        hdiutil detach "${MOUNT_POINT}" -force -quiet || true
    fi

    hdiutil attach -readwrite -noverify -noautoopen "${RW_DMG}" >/dev/null

    osascript <<EOF >/dev/null
tell application "Finder"
    tell disk "${VOLUME_NAME}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {180, 160, 840, 608}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 104
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "Bezelane.app" of container window to {178, 208}
        set position of item "Applications" of container window to {482, 208}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
EOF

    # Install custom volume icon and hide background folder after Finder closes
    cp "${PACKAGING_DIR}/Bezelane.icns" "${MOUNT_POINT}/.VolumeIcon.icns"
    SetFile -a C "${MOUNT_POINT}"
    SetFile -a V "${MOUNT_POINT}/.VolumeIcon.icns"
    SetFile -a V "${MOUNT_POINT}/.background"
    sync
    hdiutil detach "${MOUNT_POINT}" -quiet
    MOUNT_POINT=""

    echo "==> Converting to compressed UDZO DMG..."
    hdiutil convert "${RW_DMG}" -format UDZO -imagekey zlib-level=9 -o "${OUT_DMG}" >/dev/null
fi

echo "==> Verifying ${OUT_DMG}..."
hdiutil verify "${OUT_DMG}"
(cd "${DIST_DIR}" && shasum -a 256 "Bezelane.dmg" > "Bezelane.dmg.sha256")

echo "==> Done: ${OUT_DMG}"
cat "${OUT_DMG}.sha256"
