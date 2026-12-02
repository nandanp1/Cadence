# Architecture

Cadence is a Swift 6 macOS application with one Xcode application target and one hosted XCTest target. SwiftUI owns the studio and menu scenes. AppKit owns the monitor panels and the underlying Metal views.

## Time enters through one boundary

A playback adapter emits a track identifier, media position, duration, play state and monotonic host time. PlaybackController owns the adapter, queues transport commands and discards outdated async completions after a source or track change. The clock interpolates at display time, slews small residuals and reanchors on a seek, track change or discontinuity. The UI adds the user-selected timing correction in milliseconds. Every visualization samples this common clock.

A provider's polling frequency is independent of the display refresh rate. Local playback uses AVAudioPlayer with a completion delegate. The audio feature task reads the local file through AVAudioFile and Accelerate away from the render loop. The edge renderer samples the resulting onset envelope at the current media time.

## Lyric retrieval and persistence

A user-imported score takes precedence over a nearby sidecar. A local file named `recording.m4a` can use `recording.lyricsfile.yaml`, `recording.ttml`, `recording.elrc`, `recording.lrc` or another supported extension. The studio uses the bundled TTML for the demo. The optional LRCLIB provider first requests a recording by metadata and duration, then ranks search candidates. Live versions and recordings outside the duration tolerance are excluded from ambiguous matches.

The provider sends an identifying User-Agent, spaces requests, honors Retry-After, limits retries and coalesces lookups for the same recording. Cacheable successful remote records stay in a bounded, one-hour memory cache. SQLite stores user-imported source text and short-lived hashes of unsuccessful searches. The database lives in Application Support/Cadence/Lyrics.sqlite. Album artwork and recordings from the user's library stay local. Remote lyric text is excluded from the release and QA assets. [LRCLIB API](https://lrclib.net/docs.txt) · [Lyricsfile specification](https://github.com/tranxuanthang/lyricsfile/blob/main/SPECIFICATION.md)

The parser normalizes half-open cue intervals and preserves the source timing granularity. A score precomputes overlap-aware search indexes for lines and words. Estimated words carry provenance. Turning estimation off reinterprets the original source, so an estimate never becomes an authored cue after saving.

For Spotify Desktop, the track URI keys the local import and estimation preference. The current metadata and playback source identify each lookup request. A track change clears the old score before the new lookup starts. A delayed result can update only its own selection. Pause and seek update the same clock that drives the preview, applied display and immersive view. Imported scores work offline.

## Render and presentation

The motion director precomputes phrase grouping, semantic motifs, repeating hooks and section treatments. Core Text shapes runs into bounded coverage textures. A Metal command queue and cached pipelines serve multiple independent MTKViews. Shaped runs are drawn on a tessellated surface. Timing drives the mesh, masks, material response and semantic drawings. The compositor draws its own edge field with a transparent center in lighting-only mode. [Renderer detail](Motion.md)

A desktop overlay uses a nonactivating click-through NSPanel. Full-screen presentation uses an opaque NSWindow that enters a dedicated Space on the chosen monitor through AppKit. A wallpaper profile gets a solid black backdrop in full screen. Pausing holds the current frame in that Space. Escape and the native system exit return to the desktop. Each presentation hosts the production Metal surface. Applied profiles are keyed by display UUID and persisted independently from the studio's current edits. The window context supplies Retina backing size and available notch geometry.

NSWorkspace's Reduce Motion preference and the user's override reach the renderer. The exposure of controls such as overlay level and display sleep is explicit. The keep-awake assertion exists only during active presentation and playback. The application delegate keeps the app running after the studio closes. [AppKit window behaviors](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct)

## Source map

| Directory | Responsibility |
| --- | --- |
| Sources/Core | Lyrics parsers, documents and timing, SQLite, LRCLIB and playback clock |
| Sources/Playback | Source adapters, transport, metadata, original demo and local signal analysis |
| Sources/Rendering | Core Text cache, Metal program and draw pipeline, director, style compositions and semantic media |
| Sources/Studio | Studio, display profiles, inspectors, native menus, presentation panels and opt-in Debug QA |
| Tests | Parser, provider, transport, state persistence, presentation and GPU tests |
| Tools/RendererQA | Standalone production-pipeline rendering and measurement |
| Resources | Original score, artwork, app icon and dependency notice |
