# Playback sources

## Bundled score

*After Hours*, credited to Cadence Studio, is a 40-second original electronic recording at 96 BPM. The arrangement uses synthesized chords, Rhodes-like bells, bass, percussion and a formant-synthesized radio voice. The 16 lyric phrases and 55 word cues were written for the recording. The same cue sheet schedules the voice clips and exports the TTML. The offline player loops the mastered AAC and begins muted. The fallback timeline continues the silent preview if Core Audio has no output device and reports the failure in diagnostics.

`Scripts/render-demo.py` reproduces the arrangement using Python's standard library, eSpeak NG and FFmpeg. Only the authoring script needs these programs. The sleeve is original AI-generated artwork created for the demo. [eSpeak NG](https://github.com/espeak-ng/espeak-ng)

## Local files

The file provider checks local URLs with AVFoundation and rejects protected or unplayable assets. It reads common title, artist, album and artwork metadata, plays using AVAudioPlayer and samples its authoritative position approximately five times a second. User-initiated local playback unmutes the player. Supported containers and codecs depend on the macOS decoders. Opening multiple files constructs an ordered queue. Repeat loops the current recording, file completion advances through the queue, and the final item stops. Previous rewinds the current item after three seconds. [AVAudioPlayer](https://developer.apple.com/documentation/avfaudio/avaudioplayer)

A cancellable background analysis streams 1,024-sample windows through AVAudioFile, downmixes channels, and measures RMS, three FFT energy bands and spectral-onset energy using Accelerate. Inter-onset intervals give a coarse tempo estimate. The renderer can index these features by the interpolated playback time. Unreadable analysis files and recordings longer than 90 minutes use lyric-driven motion. AVAudioPlayer and display-time interpolation continue independently while analysis runs.

## Music for macOS

Selecting Apple Music connects to the macOS **Music desktop app**. The first read can request Automation access. Cadence identifies a running process with NSRunningApplication, then sends Apple events to its PID. A closed app produces an instruction to open Music. The connection reads Music's installed public scripting dictionary, including current track, persistent ID, local location, cloud status, play state, position, duration and repeat. A readable, playable, unprotected file is required. Cadence rejects subscription and prerelease library items and cloud-only or protected tracks. Native artwork is read from eligible local media. Users should select recordings they have permission to visualize. [NSRunningApplication](https://developer.apple.com/documentation/appkit/nsrunningapplication), [Apple event descriptors](https://developer.apple.com/documentation/foundation/nsappleeventdescriptor)

Transport commands address the same live process and recheck track identity. The app counts Music's one and all repeat modes as repeat enabled. Enabling repeat in Cadence selects repeat-one. Music handles volume in its own interface. A user who denied Automation can enable it in System Settings → Privacy & Security → Automation and select the source again.

Apple's program agreement restricts synchronization of MusicKit content. Cadence does not request a MusicKit token or provide a subscription-stream visualization path. [Apple Developer Program License Agreement, MusicKit terms](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/)

## Spotify Desktop

Selecting Spotify checks the installed app and running process using NSWorkspace and NSRunningApplication. The release reports status and the reason that synchronized playback is unavailable. Spotify's developer policy section III.6 prohibits synchronizing recordings with visual media. Its desktop scripting dictionary exposes transport fields, but Cadence does not use them to circumvent that restriction. Connecting this source clears the current visual timeline. [Spotify Developer Policy](https://developer.spotify.com/policy)

## Timing and permissions

Demo and local playback, file imports, analysis, artwork and cache reads are local. No provider requests credentials, accesses browser sessions, records system output or extracts a protected stream. The separate lyrics service looks up metadata only when the application requests a lookup. Music Automation is requested only after explicitly selecting its desktop source. Spotify's presence check requires no Automation permission.

## Verification on Apple Silicon

| Source | Exercised on the build Mac | Remaining verification |
| --- | --- | --- |
| Demo | Bundled AAC, artwork and TTML loaded. The transport paused, sought to 22.5 seconds, notified a stationary view and resumed. Repeat toggled and previous rewound the track. | Other audio output devices and device changes during playback. |
| Local | AVFoundation read the song tags and duration, played two files in queue order and recovered from an invalid file. Per-track timing preferences survived switching tracks. Natural completion remained at the end across subsequent polls. FFT analysis produced onsets, bass, midrange and RMS features from the bundled recording. | Codec coverage beyond the tested AAC and long-duration media. |
| Music | The installed dictionary was inspected. Selecting closed Music reported its state and left the application closed. | Interactive Automation consent, denial and following a local recording inside a running Music app. |
| Spotify Desktop | The installed dictionary and the provider policy were inspected. Source selection reported the synchronization restriction and exposed no active transport. | Streaming synchronization is unavailable under the documented policy. |

The isolated playback suite passed all six source and transport tests on an Apple M1 Max, macOS 26.3.1, using Swift 6.3. The 40-second demo duration and its title, artist and album were also checked directly against the exported AAC container.
