#!/bin/zsh
# Signs Hoppery.app with the Developer ID certificate in the keychain: first the helper programs in Contents/MacOS,
# each with its own identifier (HopperyHelper checks them), then the app. Without a certificate the app keeps its
# ad-hoc signature and asks for the password instead of using the helper.
# With the team's profile (Config/Hoppery.provisionprofile) the app also gets iCloud key-value storage.
#
#   Scripts/sign-app.sh <Hoppery.app>               local builds (no secure timestamp)
#   Scripts/sign-app.sh <Hoppery.app> --timestamp   builds for distribution
set -euo pipefail
ROOT=${0:A:h:h}
APP=$1
TIMESTAMP=--timestamp=none
[[ ${2:-} == --timestamp ]] && TIMESTAMP=--timestamp

IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
if [[ -z $IDENTITY ]]; then
  echo "No Developer ID certificate in the keychain: the app keeps its ad-hoc signature (no helper)."
  exit 0
fi
for tool suffix in HopperyAgent agent HopperyHelper helper hoppery-askpass askpass; do
  codesign --force --options runtime $TIMESTAMP --identifier "com.benjaminhuebner.Hoppery.$suffix" \
    --sign "$IDENTITY" "$APP/Contents/MacOS/$tool"
done
ENTITLEMENTS="$ROOT/Config/Hoppery.entitlements"
PROFILE="$ROOT/Config/Hoppery.provisionprofile"
PROFILE_TEAM=F6A5PBNZF2
if [[ -f $PROFILE && $IDENTITY == *"($PROFILE_TEAM)"* ]]; then
  cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
  ENTITLEMENTS="$ROOT/Config/Hoppery-iCloud.entitlements"
else
  echo "No provisioning profile for team $PROFILE_TEAM: signed without iCloud."
  rm -f "$APP/Contents/embedded.provisionprofile"
fi
codesign --force --options runtime $TIMESTAMP --entitlements "$ENTITLEMENTS" \
  --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep "$APP"
echo "Signed with: ${IDENTITY%% \(*}"
