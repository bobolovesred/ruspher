#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

./build_app.sh

STAGE="dist/dmg-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "dist/Ruspher.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

rm -f "dist/Ruspher.dmg"
hdiutil create -volname "Ruspher" -srcfolder "$STAGE" -ov -format UDZO "dist/Ruspher.dmg" >/dev/null
rm -rf "$STAGE"

echo "==> dist/Ruspher.dmg"
