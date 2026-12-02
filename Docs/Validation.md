# Validation and limitations

The build and graphical tests ran on an Apple M1 Max with a built-in Liquid Retina XDR display, macOS 26.3.1 and Xcode 26.4. The application has an arm64 macOS 15 deployment target.

## Reference comparison

Both supplied videos are portrait 720 × 1280 recordings at 30 frames per second. The Fisheye video contains about 25 seconds of footage and the conversation video contains about 12 seconds. Inspection used full-clip contact sheets, enlarged crops of the laptop screen, and consecutive frames around transitions. The externally hosted Instagram pages were throttled. The supplied video files were the primary references.

Around 4.1 seconds in the Fisheye reference, the lower stamped word rolls into a much taller central word while the previous word compresses above it. A short directional trail appears on the fast move. Elsewhere the stack collapses into a single highlighted word. Cadence implements that travel on a word mesh. Review of the first running build led to a wider stamp, less skew, visible ink on the onset, and a short pose hold across vocal breaths. [Generated transition strip](../QA/Renderer/transition.png)

In the conversation reference, words fill a dark incoming bubble beneath a route graphic while earlier content stays visible against the wallpaper. The Cadence renderer sizes the bubble from the revealed shaped runs and anticipates incoming phrases with typing dots. Frame inspection led to a continuous tail silhouette and denser procedural streets. The supplied recordings, their graphics, and the commercial recordings they contain are excluded from the project. [Conversation capture](../QA/conversation.png)

## Checks performed

- A clean build of the application and a hosted XCTest run, including real AAC playback, seek and paused-seek notifications, completion, repeat, queue changes, parser fixtures, local cache, source errors, clock drift and score sampling.
- Fisheye pose reconstruction after a seek. True GPU readback across all 23 styles. Artwork, typography and messaging cards checked in captured production output.
- Portrait and ultrawide render targets, Unicode fixtures, sustained notes, rapid transitions, instrumental intervals and lighting-only center transparency.
- A running studio window captured with ScreenCaptureKit, including a continuous change from Fisheye Visual to Native Conversation. The soundtrack was muxed from the original source recording.
- Nonactivating, click-through desktop panels, frame placement, immersive panel state, pause-based visibility and independent stored display profiles.
- Live LRCLIB lookup plus locally controlled fixtures for no-match, malformed responses, throttling, transient errors, cache and timing quality.
- Release code-signature verification, disk-image verification and comparison of the mounted app with the release executable.

## Limits to verify on other systems

- macOS 15 runtime behavior, physical multi-monitor setups, external high-refresh monitors and thermal throttling require additional hardware tests. Simulated output sizes and persisted multi-display preferences were exercised here.
- The secure login window belongs to macOS. Cadence presents inside the unlocked user session. Transparent presentation shows the desktop or other windows below the panel. Its lock-inspired clock and date do not change system authentication. [Apple Lock Screen settings](https://support.apple.com/guide/mac-help/change-lock-screen-settings-mh11784/mac)
- Spotify Desktop was closed during the 1.1.0 verification. The live LRCLIB and GPU check used controlled desktop observations. Hearing the audio alongside this release still requires a running Spotify session. Apple Music subscription streams are ineligible. A live, user-authorized Music session with a local unprotected file remains an interactive integration test. [Provider details and policy sources](Integrations.md)
- Score quality depends on the source. LRCLIB may have line timing, unsynchronized text or no match for a recording. Cadence cannot recover singer-accurate word timings from ordinary line LRC, an instrumental recording or plain text. The optional estimator uses duration and syllable weighting.
- Lyric imports are limited to 2 MiB of decoded UTF-8. The YAML reader covers the Lyricsfile 1.0 score. TTML supports parallel lyric paragraphs and timed spans, including supported clock, offset, frame and tick expressions. Sequential-container timing, document styles, layout regions and general-purpose subtitle authoring are outside this importer.
- The semantic phrase dictionary is primarily English. Other scripts retain Core Text shaping. Illustrations are artistic interpretations. Maps, transactions and weather graphics do not query real-world services.
- Motion effects use real-time approximations. The Glass material models a lit translucent surface against the scene. It cannot optically sample windows from other applications behind a transparent panel. Extremely long runs are fitted or truncated for the stage. The score reader retains the full imported text.
- Profile timings describe the measured Mac, workload and render target. They do not establish a universal 60 or 120 FPS guarantee.
- Distribution uses an ad-hoc signature. Developer ID signing, notarization and installation on a separate Mac have not been performed.

The earlier live window profile measured 59.91 frames/s for Fisheye Visual and 60.00 frames/s for Native Conversation in a 60 Hz run. [Measured intervals](../QA/window-frames.md)

The 1.1.0 hosted XCTest run on Apple Silicon passed 49 tests with zero failures. Eight studio tests exercised Spotify lookup and import, per-track persistence, pause, seek, recording changes, delayed responses, explicit retry, unsupported items and timing precision. Metal pixel comparisons covered word cues and whole-line rendering, including sustained motion, reduced motion and instrumental gaps.

The 1.1.1 suite passed 52 tests. A separate graphical run on the built-in Retina display opened the production presenter in a native full-screen Space over a green test window, using the Wallpaper profile and a paused lyric. AppKit reported full-screen entry on the selected monitor. The captured window showed an opaque stage throughout. A local Escape key event closed the presentation. A second entry exited via AppKit’s standard full-screen command. The desktop overlay remained click-through. [Full-screen capture using the original demo](../QA/full-screen.png)

For 1.1.0 a separate integration run fed Spotify desktop observations for two recording lengths into the production adapter, studio, public LRCLIB client and Metal renderer. With estimation off, the 126.0-second input for Gunna’s *made for this shit* matched a 125-second record containing 32 timed lines. The 133.493-second input loaded 32 lines with 413 timed word cues. For both edits a paused seek produced a visibly different frame, and returning to the same position reproduced the original pixels. The check retained only counts and pixel comparisons.
