#!/bin/zsh
# Run against a Debug build. Capture is limited to the app's own window.
set -euo pipefail
project_root=${0:A:h:h}
app_path=${1:?Pass the path to a Debug Cadence.app}
destination=${2:-"$project_root/QA"}
capture_temp=$(mktemp -d)
trap 'rm -rf "$capture_temp"' EXIT
mkdir -p "$destination"
CADENCE_CAPTURE_DIR="$capture_temp" "$app_path/Contents/MacOS/Cadence" -ApplePersistenceIgnoreState YES > "$capture_temp/process.log" 2>&1 &
capture_pid=$!
for (( attempt = 0; attempt < 60; attempt++ )); do
  if [[ -f "$capture_temp/capture.error" ]]; then
    cat "$capture_temp/capture.error" >&2
    exit 1
  fi
  if [[ -f "$capture_temp/capture.status" ]]; then
    if command -v ffmpeg >/dev/null && [[ -s "$capture_temp/demo-audio-start" ]]; then
      # The recording captures only window pixels. Align the bundled original demo
      # with the measured media position at capture start, without recording system audio.
      audio_start=$(cat "$capture_temp/demo-audio-start")
      ffmpeg -v error -y -i "$capture_temp/studio-demo.mp4" -ss "$audio_start" -i "$project_root/Resources/Demo/after-hours.m4a" \
        -map 0:v:0 -map 1:a:0 -c:v copy -c:a aac -b:a 128k -shortest -movflags +faststart "$capture_temp/studio-with-score.mp4"
      mv "$capture_temp/studio-with-score.mp4" "$capture_temp/studio-demo.mp4"
    fi
    for file in studio.png conversation.png studio-demo.mp4; do
      cp "$capture_temp/$file" "$destination/$file"
    done
    exit 0
  fi
  if ! kill -0 "$capture_pid" 2>/dev/null; then break; fi
  sleep 1
done
kill "$capture_pid" 2>/dev/null || true
tail -20 "$capture_temp/process.log" >&2
print -u2 'Cadence did not finish the studio capture. Use a Debug build with a logged-in window session.'
exit 1
