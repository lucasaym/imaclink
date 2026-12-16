#!/usr/bin/env bash
# Builds build/iMacLink-<version>.dmg from the two apps already in build/
# (run `bash build.sh host` and `bash build.sh viewer` first). macOS only: uses hdiutil.
# The release workflow (.github/workflows/release.yml) runs this on a GitHub Mac.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' build.sh)"
HOST="build/iMacLink Host.app"
VIEWER="build/iMacLink Viewer.app"
for app in "${HOST}" "${VIEWER}"; do
  [ -d "${app}" ] || { echo "Missing ${app}: run bash build.sh host / viewer first."; exit 1; }
  codesign --verify --deep "${app}"
done

STAGE="build/dmg"
DMG="build/iMacLink-${VERSION}.dmg"
rm -rf "${STAGE}" "${DMG}"
mkdir -p "${STAGE}"
ditto "${HOST}" "${STAGE}/iMacLink Host.app"
ditto "${VIEWER}" "${STAGE}/iMacLink Viewer.app"
ln -s /Applications "${STAGE}/Applications"
cp "docs/dmg/Read Me.txt" "${STAGE}/Read Me.txt"

# hdiutil sometimes reports "Resource busy" on CI machines: a few tries.
for attempt in 1 2 3; do
  if hdiutil create -volname "iMacLink ${VERSION}" -srcfolder "${STAGE}" -fs HFS+ -format UDZO -ov "${DMG}"; then
    break
  fi
  [ "${attempt}" -lt 3 ] || exit 1
  sleep 5
done
hdiutil verify "${DMG}"
echo "✓ ${DMG}"
