#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project Cadence.xcodeproj -scheme Cadence -configuration Debug -derivedDataPath build/DerivedData -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO test
