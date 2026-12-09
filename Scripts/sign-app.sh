#!/bin/zsh
# Signs Hoppery.app with a Developer ID certificate from the keychain, inside out: Sparkle's helpers and framework, the
# helper programs in Contents/MacOS, each with its own identifier (HopperyHelper checks them), then the app. Without a
# certificate the app keeps its ad-hoc signature and asks for the password instead of using the helper.
# With the team's profile (Config/Hoppery.provisionprofile) the app also gets iCloud key-value storage.
#
#   Scripts/sign-app.sh <Hoppery.app>               local builds (no secure timestamp)
#   Scripts/sign-app.sh <Hoppery.app> --timestamp   builds for distribution
#
# SIGN_IDENTITY picks a certificate by part of its name or its SHA-1 when the keychain holds several.
set -euo pipefail
ROOT=${0:A:h:h}
APP=$1
TIMESTAMP=--timestamp=none
[[ ${2:-} == --timestamp ]] && TIMESTAMP=--timestamp

LINE=$(security find-identity -v -p codesigning | grep -F '"Developer ID Application: ' | grep -F -- "${SIGN_IDENTITY:-}" | head -1 || true)
if [[ -z $LINE ]]; then
  echo "No Developer ID certificate in the keychain: the app keeps its ad-hoc signature (no helper)."
  exit 0
fi
# The SHA-1 stays unambiguous when several certificates share a name.
IDENTITY=$(awk '{ print $2 }' <<<"$LINE")
NAME=$(sed -n 's/.*"\(.*\)".*/\1/p' <<<"$LINE")

sign() {
  codesign --force --options runtime $TIMESTAMP --sign "$IDENTITY" "$@"
}

SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
if [[ -d $SPARKLE ]]; then
  # Sparkle's XPC services are only for sandboxed apps.
  rm -rf "$SPARKLE/XPCServices" "$SPARKLE/Versions/B/XPCServices"
  sign "$SPARKLE/Versions/B/Autoupdate"
  sign "$SPARKLE/Versions/B/Updater.app"
  sign "$SPARKLE"
fi

for tool suffix in HopperyAgent agent HopperyHelper helper hoppery-askpass askpass; do
  sign --identifier "com.benjaminhuebner.Hoppery.$suffix" "$APP/Contents/MacOS/$tool"
done

ENTITLEMENTS="$ROOT/Config/Hoppery.entitlements"
PROFILE="$ROOT/Config/Hoppery.provisionprofile"
PROFILE_TEAM=F6A5PBNZF2
if [[ -f $PROFILE && $NAME == *"($PROFILE_TEAM)"* ]]; then
  cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
  ENTITLEMENTS="$ROOT/Config/Hoppery-iCloud.entitlements"
else
  echo "No provisioning profile for team $PROFILE_TEAM: signed without iCloud."
  rm -f "$APP/Contents/embedded.provisionprofile"
fi
sign --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --strict --deep "$APP"
echo "Signed with: ${NAME%% \(*} ($IDENTITY)"
