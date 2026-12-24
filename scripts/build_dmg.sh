#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${ROOT}/HPC Task Monitor.app"
DIST="${ROOT}/dist"
VERSION="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "${ROOT}/app/Info.plist")"
DMG="${DIST}/HPC-Task-Monitor-${VERSION}-universal.dmg"
STAGE="$(mktemp -d /private/tmp/hpc-task-monitor-dmg.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

zsh "${ROOT}/scripts/build_app.sh"

mkdir -p "${DIST}"
ditto --norsrc --noextattr --noqtn "${APP}" "${STAGE}/HPC Task Monitor.app"
cp "${ROOT}/INSTALL.txt" "${STAGE}/INSTALL.txt"
ln -s /Applications "${STAGE}/Applications"
xattr -cr "${STAGE}/HPC Task Monitor.app"
xattr -c "${STAGE}/HPC Task Monitor.app"
codesign --force --deep --sign - "${STAGE}/HPC Task Monitor.app"
codesign --verify --deep --strict --verbose=2 "${STAGE}/HPC Task Monitor.app"

hdiutil create \
    -volname "HPC Task Monitor" \
    -srcfolder "${STAGE}" \
    -ov \
    -format UDZO \
    "${DMG}"

hdiutil verify "${DMG}"

echo "Built ${DMG}"
