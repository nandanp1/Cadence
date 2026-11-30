#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
work="$(mktemp -d -t cadence-renderqa)"
trap 'rm -rf "$work"' EXIT
out="${1:-QA/Renderer}"
mkdir -p "$out"
mkdir -p "$work/CadenceQA.app/Contents/MacOS" "$work/CadenceQA.app/Contents/Resources"
cp Sources/Rendering/CadenceShaders.metal "$work/CadenceQA.app/Contents/Resources/"
cat > "$work/CadenceQA.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>CadenceQA</string><key>CFBundleIdentifier</key><string>studio.cadence.rendererqa</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
PLIST
xcrun swiftc -swift-version 6 -O -parse-as-library Sources/Core/LyricDocument.swift Sources/Studio/StudioOptions.swift Sources/Rendering/*.swift Tools/RendererQA/*.swift -o "$work/CadenceQA.app/Contents/MacOS/CadenceQA"
"$work/CadenceQA.app/Contents/MacOS/CadenceQA" Resources/Demo/after-hours.ttml "$out" "$work"
if (( $+commands[ffmpeg] )); then
    ffmpeg -v error -i "$work/roll-%02d.png" -vf 'scale=320:180,tile=5x3:padding=2:color=#38353b' -frames:v 1 -y "$out/transition.png"
    ffmpeg -v error -i "$work/style-%02d.png" -vf 'tile=5x5:padding=3:color=#38353b' -frames:v 1 -y "$out/styles.jpg"
fi
