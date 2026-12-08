#!/bin/zsh
# Builds a signed Release copy into Build/Local/Hoppery.app.
set -euo pipefail
ROOT=${0:A:h:h}
cd "$ROOT"
command -v xcodegen >/dev/null && xcodegen generate --quiet
LOG="$ROOT/Build/build-local.log"
mkdir -p "$ROOT/Build"
echo "Building Hoppery (Release) …"
if ! xcodebuild -project Hoppery.xcodeproj -scheme Hoppery -configuration Release \
      -derivedDataPath "$ROOT/Build/DerivedData" build > "$LOG" 2>&1; then
  grep -E "error:" "$LOG" | sort -u | head -20 || true
  echo "Build failed. Full log: $LOG"
  exit 1
fi
rm -rf "$ROOT/Build/Local"
mkdir -p "$ROOT/Build/Local"
ditto "$ROOT/Build/DerivedData/Build/Products/Release/Hoppery.app" "$ROOT/Build/Local/Hoppery.app"
zsh "$ROOT/Scripts/sign-app.sh" "$ROOT/Build/Local/Hoppery.app"
# macOS opens an app by its bundle identifier ("Quit & Reopen", login items) and finds the unsigned build product
# again after an unregister, so it goes; the next build makes it anew.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -u "$ROOT/Build/DerivedData/Build/Products/Release/Hoppery.app" 2>/dev/null || true
rm -rf "$ROOT/Build/DerivedData/Build/Products/Release/Hoppery.app"
"$LSREGISTER" -f "$ROOT/Build/Local/Hoppery.app"
# ditto keeps the old modification date, which would keep the Dock showing a stale icon.
touch "$ROOT/Build/Local/Hoppery.app"
echo "Done: $ROOT/Build/Local/Hoppery.app"
