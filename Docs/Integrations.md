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

Selecting Spotify Desktop connects to the running client through the Spotify.sdef scripting dictionary shipped inside Spotify.app. The adapter addresses the process identifier and requests macOS Automation access. Once connected, it reads title, artist, album, current URI, artwork URL, duration, position, play state and repeat capability. The app interpolates time between 700 ms observations. It converts Spotify’s millisecond track duration and second-based playhead into a common unit. Metadata is refreshed on track changes and the active track is rechecked before issuing a user-selected transport command.

Cadence displays the original cover when Spotify supplies a supported HTTPS artwork URL and links eligible tracks and episodes back to Spotify. The connection uses local Apple events for player state. It requires neither Spotify API credentials nor a Cadence account. A permission denial, closed client, missing track or unsupported repeat context is reported directly. After changing Automation permission in System Settings, use Reconnect.

Spotify handles audio playback. Cadence accepts songs with a Spotify track or local-file URI and reads player state through macOS Automation. A local SQLite import keyed by the URI has first priority. If automatic lookup is on, Cadence sends the title, artist, album and duration to LRCLIB. The studio and display panels sample the resulting score against the interpolated playhead. Episodes and ads do not trigger lyric lookup. The track’s timing badge identifies line, word, segment, mixed, estimated or plain text coverage. The optional estimator and any imported score are remembered per recording.

The integration uses the scripting dictionary shipped with the desktop client. It does not use the Spotify Web API, a Spotify playback SDK, Spotify’s lyric service or audio capture. Spotify publishes separate rules for applications using its developer platform, including restrictions on syncing recordings accessed through that platform. Cadence has no claimed endorsement or special licensing arrangement with Spotify. Use lyrics and recordings you have permission to visualize or share. [Spotify compliance guidance](https://developer.spotify.com/compliance-tips) · [Spotify Developer Terms](https://developer.spotify.com/terms) · [LRCLIB API](https://lrclib.net/docs.txt)

## Timing and permissions

Demo and local playback, file imports, analysis, artwork and cache reads are local. No provider requests credentials, accesses browser sessions, records system output or extracts a protected stream. The separate lyrics service looks up metadata only when the application requests a lookup. Selecting a desktop player requests Automation permission for that player. Closing or switching the connection releases the adapter.

## Verification on Apple Silicon

| Source | Exercised on the build Mac | Remaining verification |
| --- | --- | --- |
| Demo | Bundled AAC, artwork and TTML loaded. The transport paused, sought to 22.5 seconds, notified a stationary view and resumed. Repeat toggled and previous rewound the track. | Other audio output devices and device changes during playback. |
| Local | AVFoundation read the song tags and duration, played two files in queue order and recovered from an invalid file. Per-track timing preferences survived switching tracks. Natural completion remained at the end across subsequent polls. FFT analysis produced onsets, bass, midrange and RMS features from the bundled recording. | Codec coverage beyond the tested AAC and long-duration media. |
| Music | The installed dictionary was inspected. Selecting closed Music reported its state and left the application closed. | Interactive Automation consent, denial and following a local recording inside a running Music app. |
| Spotify Desktop | 1.0.1 read a live track from the running desktop client on the build Mac. For 1.1.0, controlled desktop observations drove the production studio against the public LRCLIB service and the Metal renderer. The short and long edits of the same song selected different timing data. | Spotify Desktop was closed during the 1.1.0 verification. The new build still needs a live comparison against audio from the listener’s Spotify session. |

The isolated playback suite passed all six source and transport tests on an Apple M1 Max, macOS 26.3.1, using Swift 6.3. The 40-second demo duration and its title, artist and album were also checked directly against the exported AAC container.
