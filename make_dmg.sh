#!/bin/bash
# Builds build/HideMenu.dmg containing HideMenu.app and an Applications shortcut.
set -euo pipefail
cd "$(dirname "$0")"
./build_app.sh
STAGE=build/dmg
rm -rf "$STAGE" build/HideMenu.dmg
mkdir -p "$STAGE"
cp -R build/HideMenu.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "HideMenu" -srcfolder "$STAGE" -ov -format UDZO build/HideMenu.dmg
rm -rf "$STAGE"
echo "Built build/HideMenu.dmg"
