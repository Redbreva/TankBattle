#!/bin/zsh
# Builds and serves Tank Battle Web outside iCloud Drive in ~/Developer/Builds/TankBattle-Web/site
# Usage: ./web.sh build | serve
set -euo pipefail

HERE="${0:A:h}"
REPO="$(dirname "$HERE")"
BUILD_DIR="${WEB_BUILD_DIR:-$HOME/Developer/Builds/TankBattle-Web}"
SITE="$BUILD_DIR/site"
PORT="${PORT:-8154}"
CMD="${1:-build}"

case "$CMD" in
  build)
    rm -rf "$SITE"
    mkdir -p "$SITE"
    cp "$HERE/index.html" "$HERE/style.css" "$HERE/tankbattle.js" "$HERE/webgl.js" "$HERE/audio.js" "$SITE/"
    cp "$REPO/Sources/TankBattleApp/Resources/TankAssets.mesh" "$SITE/TankAssets.mesh"
    if [[ -f "$REPO/assets/AppIcon.png" ]]; then
      cp "$REPO/assets/AppIcon.png" "$SITE/AppIcon.png"
    fi
    ls -lh "$SITE"
    echo "Built Tank Battle Web in $SITE"
    ;;
  serve)
    if [[ ! -f "$SITE/index.html" ]]; then
      "$0" build
    fi
    echo "Serving Tank Battle Web at http://127.0.0.1:$PORT/"
    exec python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$SITE"
    ;;
  *)
    echo "Usage: $0 build | serve" >&2
    exit 1
    ;;
esac
