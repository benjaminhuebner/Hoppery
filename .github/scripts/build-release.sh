#!/bin/bash
# Usage: build-release.sh <version> <build-number> <empty-output-dir>
# Builds Hoppery.app for Apple silicon and Intel, signs it with Developer ID (Scripts/sign-app.sh, which needs
# Config/Hoppery.provisionprofile for iCloud), checks the result, notarizes the app and packs it into Hoppery.dmg.
# Notary credentials: NOTARY_KEY_PATH + NOTARY_KEY_ID + NOTARY_ISSUER_ID, or NOTARY_PROFILE.
# SKIP_NOTARIZATION=1 only builds and signs, for a local dry run.
set -euo pipefail

usage="usage: build-release.sh <version> <build-number> <empty-output-dir>"
version=${1:?$usage}
build=${2:?$usage}
out=${3:?$usage}
team=${TEAM_ID:-F6A5PBNZF2}
root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)

if [[ -e $out && -n $(ls -A "$out") ]]; then
  echo "error: $out is not empty" >&2
  exit 1
fi
mkdir -p "$out"

if [[ ${SKIP_NOTARIZATION:-} == 1 ]]; then
  notary=()
elif [[ -n ${NOTARY_KEY_PATH:-} ]]; then
  notary=(--key "$NOTARY_KEY_PATH" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER_ID:?}")
elif [[ -n ${NOTARY_PROFILE:-} ]]; then
  notary=(--keychain-profile "$NOTARY_PROFILE")
else
  echo "error: no notary credentials (see the usage lines at the top of this script)" >&2
  exit 1
fi

if [[ ! -f $root/Config/Hoppery.provisionprofile ]]; then
  echo "error: Config/Hoppery.provisionprofile is missing; without it the app has no iCloud" >&2
  exit 1
fi

identity=$(security find-identity -v -p codesigning |
  awk -v team="($team)\"" '/"Developer ID Application: / && index($0, team) { print $2; exit }')
if [[ -z $identity ]]; then
  echo "error: no valid Developer ID Application identity for team $team" >&2
  exit 1
fi

notarize() {
  local upload=$1 staple=$2 result id status
  if [[ ${SKIP_NOTARIZATION:-} == 1 ]]; then
    echo "Skipping notarization of $upload"
    return
  fi
  result=$(xcrun notarytool submit "$upload" "${notary[@]}" --wait --timeout 1h --output-format json) || true
  id=$(plutil -extract id raw -o - - <<<"$result") || { echo "error: notarytool: $result" >&2; exit 1; }
  status=$(plutil -extract status raw -o - - <<<"$result")
  xcrun notarytool log "$id" "${notary[@]}"
  if [[ $status != Accepted ]]; then
    echo "error: notarization of $upload ended as $status" >&2
    exit 1
  fi
  xcrun stapler staple "$staple"
  xcrun stapler validate "$staple"
}

(cd "$root" && xcodegen generate --quiet)
# A generic destination builds every architecture; "My Mac" would build only the runner's.
xcodebuild build \
  -project "$root/Hoppery.xcodeproj" \
  -scheme Hoppery \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$out/DerivedData" \
  -quiet \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$build"

mkdir "$out/export"
app=$out/export/Hoppery.app
ditto "$out/DerivedData/Build/Products/Release/Hoppery.app" "$app"
SIGN_IDENTITY=$identity zsh "$root/Scripts/sign-app.sh" "$app" --timestamp

codesign -d --entitlements - --xml "$app" >"$out/entitlements.plist" 2>/dev/null
codesign -d --extract-certificates="$out/certificate-" "$app" 2>/dev/null
security cms -D -i "$app/Contents/embedded.provisionprofile" >"$out/profile.plist"
python3 -I - "$out" "$app" "$version" "$build" "$team" <<'PY'
import plistlib
import subprocess
import sys

out, app, version, build, team = sys.argv[1:]


def load(path):
    with open(path, "rb") as file:
        return plistlib.load(file)


def identifier(path):
    details = subprocess.run(["codesign", "-dv", path], capture_output=True, text=True).stderr
    return next((line.split("=", 1)[1] for line in details.splitlines() if line.startswith("Identifier=")), None)


def architectures(path):
    return set(subprocess.run(["lipo", "-archs", path], capture_output=True, text=True).stdout.split())


info = load(f"{app}/Contents/Info.plist")
entitlements = load(f"{out}/entitlements.plist")
profile = load(f"{out}/profile.plist")
with open(f"{out}/certificate-0", "rb") as file:
    leaf = file.read()
tools = {"HopperyAgent": "agent", "HopperyHelper": "helper", "hoppery-askpass": "askpass"}
programs = [f"{app}/Contents/MacOS/{name}" for name in ["Hoppery", *tools]]
checks = {
    "version": info["CFBundleShortVersionString"] == version,
    "build number": info["CFBundleVersion"] == build,
    "update feed and key": bool(info.get("SUFeedURL")) and bool(info.get("SUPublicEDKey")),
    "iCloud key-value store": entitlements.get("com.apple.developer.ubiquity-kvstore-identifier")
    == f"{team}.com.benjaminhuebner.Hoppery",
    "profile holds the signing certificate": leaf in profile.get("DeveloperCertificates", []),
    "no get-task-allow": not entitlements.get("com.apple.security.get-task-allow"),
    "helper identifiers": all(
        identifier(f"{app}/Contents/MacOS/{name}") == f"com.benjaminhuebner.Hoppery.{suffix}"
        for name, suffix in tools.items()
    ),
    "Apple silicon and Intel": all(architectures(path) >= {"arm64", "x86_64"} for path in programs),
}
failed = [name for name, passed in checks.items() if not passed]
if failed:
    sys.exit("error: the signed app fails: " + ", ".join(failed))
PY

ditto -c -k --keepParent "$app" "$out/Hoppery.zip"
notarize "$out/Hoppery.zip" "$app"

mkdir "$out/dmg"
ditto "$app" "$out/dmg/Hoppery.app"
ln -s /Applications "$out/dmg/Applications"
# Disk image creation sometimes fails with "Resource busy" on CI runners; a retry gets through.
for attempt in 1 2 3; do
  rm -f "$out/Hoppery.dmg"
  diskutil image create from --format ULFO --volumeName Hoppery "$out/dmg" "$out/Hoppery.dmg" && break
  if [[ $attempt == 3 ]]; then exit 1; fi
  sleep 10
done
codesign --sign "$identity" --timestamp "$out/Hoppery.dmg"
notarize "$out/Hoppery.dmg" "$out/Hoppery.dmg"

if [[ ${SKIP_NOTARIZATION:-} != 1 ]]; then
  spctl --assess --type execute --verbose=2 "$app"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$out/Hoppery.dmg"
fi
echo "$out/Hoppery.dmg"
