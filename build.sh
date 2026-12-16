#!/usr/bin/env bash
# iMacLink — compilation sans Xcode (les Command Line Tools suffisent : xcode-select --install).
#
#   bash build.sh                         # détecte la machine : iMac -> Viewer, sinon -> Host
#   bash build.sh --install               # idem + copie dans /Applications et lance
#   bash build.sh host [--install]        # l'app de barre de menus du Mac principal
#   bash build.sh viewer [--install]      # l'app plein écran de l'iMac (compilée pour Intel par défaut)
#   bash build.sh viewer --deploy moi@mon-imac.local
#                                         # compile le Viewer ici, le copie sur l'iMac par SSH,
#                                         # l'installe dans /Applications et le relance
#   bash build.sh all --install --deploy moi@mon-imac.local
#                                         # les deux d'un coup : Host ici, Viewer sur l'iMac
#   Option : --arch x86_64|arm64          # architecture du Viewer (x86_64 par défaut, pour les iMac Intel)
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.5.1"
TARGET=""
INSTALL=0
DEPLOY=""
VARCH=""

say() { printf '\033[1m▸ %s\033[0m\n' "$*"; }
usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    host|viewer|all) TARGET="$1" ;;
    --install) INSTALL=1 ;;
    --deploy)
      shift
      DEPLOY="${1:-}"
      if [ -z "${DEPLOY}" ]; then echo "--deploy attend user@hôte (ex. moi@mon-imac.local)"; exit 1; fi
      ;;
    --arch)
      shift
      VARCH="${1:-}"
      ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Argument inconnu : ${1}"; usage; exit 1 ;;
  esac
  shift
done

MODEL="$(sysctl -n hw.model 2>/dev/null || echo unknown)"
if [ -z "${TARGET}" ]; then
  if [ -n "${DEPLOY}" ]; then
    TARGET="viewer"
  elif [[ "${MODEL}" == iMac* ]]; then
    TARGET="viewer"
  else
    TARGET="host"
  fi
  say "Machine « ${MODEL} » : je compile le ${TARGET} (force avec 'bash build.sh host|viewer|all')."
fi

command -v swiftc >/dev/null || { echo "swiftc introuvable. Lance : xcode-select --install"; exit 1; }
mkdir -p build

write_plist() { # $1 = fichier, $2 = exécutable, $3 = bundle id, $4 = nom, $5 = macOS min, $6 = LSUIElement, $7 = extra
  cat > "$1" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$2</string>
  <key>CFBundleIdentifier</key><string>$3</string>
  <key>CFBundleName</key><string>$4</string>
  <key>CFBundleDisplayName</key><string>$4</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>$5</string>
  <key>LSUIElement</key><$6/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>© Lucas Aymard</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>NSLocalNetworkUsageDescription</key><string>iMacLink connects this Mac to the iMac through the Thunderbolt or Ethernet cable.</string>
  <key>NSBonjourServices</key><array><string>_imaclink._tcp</string></array>
$7
</dict>
</plist>
PLIST
}

# ─── Host ────────────────────────────────────────────────────────────────────
build_host() {
  NAME="iMacLink Host"; EXE="iMacLinkHost"; BID="com.lucasaymard.imaclink.host"
  APP="build/${NAME}.app"
  local arch
  arch="$(uname -m)"
  rm -rf "${APP}"; mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources/i18n"
  cp Resources/AppIcon.icns Resources/StatusIcon.png Resources/StatusIcon@2x.png "${APP}/Contents/Resources/"
  cp Resources/i18n/*.json "${APP}/Contents/Resources/i18n/"
  cp -R Resources/InfoPlist/*.lproj "${APP}/Contents/Resources/"   # demandes d'autorisation traduites
  say "Compilation du Host ${VERSION} (${arch}, macOS 13+)…"
  swiftc -O -target "${arch}-apple-macos13.0" \
    -import-objc-header Host/VirtualDisplay.h \
    Shared/*.swift Host/*.swift \
    -o "${APP}/Contents/MacOS/${EXE}"
  write_plist "${APP}/Contents/Info.plist" "${EXE}" "${BID}" "${NAME}" "13.0" "true" \
    "  <key>NSAudioCaptureUsageDescription</key><string>iMacLink plays the Mac's sound on the iMac's speakers.</string>"
  codesign --force --sign - "${APP}" >/dev/null
  say "✓ ${APP}"
}

install_host() {
  local dest="/Applications/${NAME}.app"
  say "Installation dans /Applications…"
  pkill -x "${EXE}" 2>/dev/null || true
  sleep 0.5
  rm -rf "${dest}"
  ditto "${APP}" "${dest}"
  xattr -dr com.apple.quarantine "${dest}" 2>/dev/null || true
  # Signature ad hoc = nouvelle identité à chaque build : on remet les autorisations à zéro
  # pour que macOS les redemande proprement.
  tccutil reset ScreenCapture "${BID}" >/dev/null 2>&1 || true
  tccutil reset AudioCapture "${BID}" >/dev/null 2>&1 || true
  tccutil reset Accessibility "${BID}" >/dev/null 2>&1 || true
  touch "${dest}" # rafraîchit l'icône dans le Finder et le Dock
  echo "ℹ︎ Au premier lancement : autorise « ${NAME} » dans Réglages Système › Confidentialité et sécurité ›"
  echo "  Enregistrement de l'écran (et l'enregistrement audio du système pour le son), puis relance-le."
  echo "  Pour piloter le Mac avec le clavier et la souris de l'iMac : Accessibilité aussi."
  open "${dest}"
  say "✓ Installé dans /Applications et lancé."
}

# ─── Viewer ──────────────────────────────────────────────────────────────────
build_viewer() {
  NAME="iMacLink Viewer"; EXE="iMacLinkViewer"; BID="com.lucasaymard.imaclink.viewer"
  APP="build/${NAME}.app"
  local arch="${VARCH}"
  if [ -z "${arch}" ]; then
    if [[ "${MODEL}" == iMac* ]]; then arch="$(uname -m)"; else arch="x86_64"; fi
  fi
  # Compilé sur la machine elle-même : macOS 10.15+.
  # Compilé pour une autre architecture (Viewer Intel depuis un Mac Apple Silicon) : les Command Line
  # Tools n'ont pas les bibliothèques de compatibilité Swift Intel nécessaires avant macOS 12.3,
  # donc on vise 12.3+ (l'iMac 2015 est sous Monterey 12.7).
  #   La dernière (swiftCompatibility56, demandée sous macOS 13) n'existe pas non plus en Intel :
  #   on ne la lie pas (-runtime-compatibility-version none). Le Viewer n'utilise rien de ce qu'elle corrige.
  local vmin="10.15"
  rm -rf "${APP}"; mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources/i18n"
  cp Resources/AppIcon.icns "${APP}/Contents/Resources/"
  cp Resources/i18n/*.json "${APP}/Contents/Resources/i18n/"
  cp -R Resources/InfoPlist/*.lproj "${APP}/Contents/Resources/"
  if [ "${arch}" != "$(uname -m)" ]; then
    vmin="12.3"
    say "Compilation du Viewer ${VERSION} (${arch} depuis $(uname -m), macOS ${vmin}+)…"
    swiftc -O -target "${arch}-apple-macos${vmin}" -runtime-compatibility-version none \
      Shared/*.swift Viewer/*.swift \
      -o "${APP}/Contents/MacOS/${EXE}"
  else
    say "Compilation du Viewer ${VERSION} (${arch}, macOS ${vmin}+)…"
    swiftc -O -target "${arch}-apple-macos${vmin}" \
      Shared/*.swift Viewer/*.swift \
      -o "${APP}/Contents/MacOS/${EXE}"
  fi
  write_plist "${APP}/Contents/Info.plist" "${EXE}" "${BID}" "${NAME}" "${vmin}" "false" ""
  codesign --force --sign - "${APP}" >/dev/null
  say "✓ ${APP}"
}

install_viewer_local() {
  local dest="/Applications/${NAME}.app"
  say "Installation dans /Applications…"
  launchctl bootout "gui/$(id -u)/${BID}" 2>/dev/null || true
  pkill -x "${EXE}" 2>/dev/null || true
  sleep 0.5
  rm -rf "${dest}"
  ditto "${APP}" "${dest}"
  xattr -dr com.apple.quarantine "${dest}" 2>/dev/null || true
  touch "${dest}"
  open "${dest}"
  say "✓ Installé dans /Applications et lancé."
}

deploy_viewer() {
  local dest="$1"
  local zip="build/iMacLinkViewer.zip"
  rm -f "${zip}"
  ditto -c -k --keepParent "${APP}" "${zip}"
  say "Copie vers ${dest}…"
  scp -q "${zip}" "${dest}:/tmp/iMacLinkViewer.zip"
  say "Installation sur l'iMac…"
  ssh "${dest}" 'bash -s' <<'REMOTE'
set -e
APP="/Applications/iMacLink Viewer.app"
LABEL="com.lucasaymard.imaclink.viewer"
AGENT="${HOME}/Library/LaunchAgents/${LABEL}.plist"
UID_NUM="$(id -u)"
launchctl bootout "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
pkill -x iMacLinkViewer 2>/dev/null || true
sleep 1
rm -rf "${APP}"
ditto -x -k /tmp/iMacLinkViewer.zip /Applications/
rm -f /tmp/iMacLinkViewer.zip
xattr -dr com.apple.quarantine "${APP}" 2>/dev/null || true
touch "${APP}"
if [ -f "${AGENT}" ] && launchctl bootstrap "gui/${UID_NUM}" "${AGENT}" 2>/dev/null; then
  echo "  Viewer relancé (lancement automatique)."
elif open "${APP}" 2>/dev/null; then
  echo "  Viewer lancé."
else
  echo "  ⚠︎ Installé, mais impossible de le lancer à distance : ouvre « iMacLink Viewer » sur l'iMac."
fi
REMOTE
  say "✓ Viewer installé sur ${dest}."
}

# ─── Exécution ───────────────────────────────────────────────────────────────
if [ "${TARGET}" = "host" ] || [ "${TARGET}" = "all" ]; then
  build_host
  if [ "${INSTALL}" = 1 ]; then install_host; fi
fi
if [ "${TARGET}" = "viewer" ] || [ "${TARGET}" = "all" ]; then
  build_viewer
  if [ -n "${DEPLOY}" ]; then
    deploy_viewer "${DEPLOY}"
  elif [ "${INSTALL}" = 1 ]; then
    install_viewer_local
  fi
fi
