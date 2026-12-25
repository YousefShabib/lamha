#!/bin/bash
# Builds Lamha, installs it in /Applications and starts it.
set -euo pipefail
trap 'echo "error: build.sh stopped at line $LINENO"' ERR
cd "$(dirname "$0")"
swift build -c release
# Assemble and sign away from the Desktop: Finder tags files there, which makes signing fail at random.
STAGE=$(mktemp -d); trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Lamha.app"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Lamha "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
mkdir -p "$APP/Contents/Resources"; cp -R Resources/*.shortcut Resources/*.lproj Resources/AppIcon.icns "$APP/Contents/Resources/"
# A stable signature keeps the macOS permissions between builds.
ID=$(security find-identity -v -p codesigning | awk 'NR==1 && /[0-9A-F]{40}/{print $2}')
xattr -cr "$APP"
# Signing can fail for a moment (keychain busy), so retry, and never install an unsigned build.
for try in 1 2 3; do
  codesign --force --sign "${ID:--}" "$APP" && codesign --verify "$APP" && break
  [ $try = 3 ] && { echo "error: signing failed, nothing was installed"; exit 1; }
  echo "signing failed, retrying"; sleep 1
done
rm -rf dist
if [ "${1:-}" = "--no-install" ]; then mkdir -p dist; cp -R "$APP" dist/; exit 0; fi
DEST="/Applications/Lamha.app"
pkill -x Lamha && sleep 0.5 || true
rm -rf "$DEST"; cp -R "$APP" "$DEST"
rm -rf "$HOME/Applications/Lamha.app"      # where earlier builds were installed
ln -sfn "$DEST" Lamha.app                  # a shortcut to it in this folder
open "$DEST" --args ${OPEN_ARGS:-}
echo "Installed: $DEST"
