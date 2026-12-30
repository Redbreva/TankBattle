#!/bin/zsh
# Builds Tank Battle.app and packages it for release:
#   ~/Developer/Builds/TankBattle/dist/TankBattle-v<version>-macOS-arm64.dmg, .zip and SHA256SUMS-v<version>.txt
# Both downloads include Tank Battle.app and TankBattle_UserGuide.pdf.
set -euo pipefail

cd "$(dirname "$0")"
VERSION="${1:-1.0.2}"
NAME="TankBattle-v${VERSION}-macOS-arm64"
BUILD_DIR="${TANKBATTLE_BUILD_DIR:-$HOME/Developer/Builds/TankBattle}"
DIST="$BUILD_DIR/dist"
APP="$BUILD_DIR/Tank Battle.app"

./bundle_app.sh

python3 docs/guide/build_guide.py
GUIDE="TankBattle_UserGuide.pdf"

mkdir -p "$DIST"
rm -f "$DIST/${NAME}.zip" "$DIST/${NAME}.dmg" "$DIST/SHA256SUMS-v${VERSION}.txt"

STAGE="$(mktemp -d)"
mkdir -p "$STAGE/$NAME"
ditto --norsrc --noextattr "$APP" "$STAGE/$NAME/Tank Battle.app"
cp "$GUIDE" "$STAGE/$NAME/"
(cd "$STAGE" && ditto -c -k --norsrc --noextattr --keepParent "$NAME" "$DIST/${NAME}.zip")
ln -s /Applications "$STAGE/$NAME/Applications"
hdiutil create -volname "Tank Battle ${VERSION}" -srcfolder "$STAGE/$NAME" -ov -format UDZO -fs HFS+ "$DIST/${NAME}.dmg" >/dev/null
rm -rf "$STAGE"

(cd "$DIST" && shasum -a 256 "${NAME}.dmg" "${NAME}.zip" > "SHA256SUMS-v${VERSION}.txt")
ls -l "$DIST"
cat "$DIST/SHA256SUMS-v${VERSION}.txt"
