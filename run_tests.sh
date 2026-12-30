#!/bin/zsh
# Runs TankBattleCoreTests with SwiftPM's build folder outside iCloud Drive.
set -euo pipefail
cd "$(dirname "$0")"
BUILD_DIR="${TANKBATTLE_BUILD_DIR:-$HOME/Developer/Builds/TankBattle}"
mkdir -p "$BUILD_DIR"
swift test -c release --scratch-path "$BUILD_DIR/.build" "$@"
