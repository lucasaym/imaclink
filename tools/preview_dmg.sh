#!/usr/bin/env bash
# Opens a disk image and takes a picture of its window: bash tools/preview_dmg.sh build/App.dmg preview.png
set -euo pipefail
MOUNT="$(hdiutil attach -noverify -noautoopen "$1" | awk -F'\t' '/\/Volumes\// { print $NF }')"
ls -lA@ "${MOUNT}"
open "${MOUNT}"
sleep 8
screencapture -x "$2"
hdiutil detach -quiet "${MOUNT}" || true
