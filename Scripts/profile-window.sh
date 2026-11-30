#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-build/DerivedData/Build/Products/Debug/Cadence.app}"
output="${2:-$PWD/QA/window-frames.md}"
[[ -x "$app/Contents/MacOS/Cadence" ]] || { echo "Build the Debug app first." >&2; exit 1; }
CADENCE_PROFILE_FILE="$output" "$app/Contents/MacOS/Cadence" -ApplePersistenceIgnoreState YES
