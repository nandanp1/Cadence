#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-Release}"
case "$configuration" in Release|Debug) ;; *) echo "Expected Release or Debug" >&2; exit 2 ;; esac
xcodebuild -project Cadence.xcodeproj -scheme Cadence -configuration "$configuration" -derivedDataPath build/DerivedData -destination 'platform=macOS,arch=arm64' build
mkdir -p dist
stage="$(mktemp -d dist/.stage-XXXXXX)"
trap 'rm -rf "$stage"' EXIT
ditto "build/DerivedData/Build/Products/$configuration/Cadence.app" "$stage/Cadence.app"
codesign --verify --deep --strict "$stage/Cadence.app"
# Replace the generated distribution bundle so switching configurations leaves no stale files.
if [[ -d dist/Cadence.app ]]; then mv dist/Cadence.app "$stage/previous.app"; fi
if ! mv "$stage/Cadence.app" dist/Cadence.app; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" dist/Cadence.app; fi
    exit 1
fi
