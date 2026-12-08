#!/bin/zsh
# Refreshes the copy of the Hoppery API that ships with the app (used offline and on first launch).
set -euo pipefail

BASE=https://hoppery.benjaminhuebner.com/api/v1
ROOT=${0:A:h:h}
DEST=$ROOT/Packages/HopperyKit/Sources/BrewCatalog/Resources
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for name in casks formulae discover; do
  curl -fsS --compressed "$BASE/$name.json" -o "$TMP/$name.json"
  /usr/bin/python3 -I -c 'import json, sys; json.load(open(sys.argv[1]))' "$TMP/$name.json"
done
mv "$TMP/casks.json" "$DEST/SeedCasks.json"
mv "$TMP/formulae.json" "$DEST/SeedFormulae.json"
mv "$TMP/discover.json" "$DEST/SeedDiscover.json"
echo "Updated SeedCasks.json, SeedFormulae.json and SeedDiscover.json from $BASE"
