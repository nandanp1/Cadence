#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh Release
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto dist/Cadence.app "$stage/Cadence.app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -volname Cadence -srcfolder "$stage" -format UDZO dist/Cadence-AppleSilicon.dmg
hdiutil verify dist/Cadence-AppleSilicon.dmg
(cd dist && shasum -a 256 Cadence-AppleSilicon.dmg > SHA256SUMS)
