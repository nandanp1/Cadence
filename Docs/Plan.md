# Implementation plan

1. Inspect the supplied recordings at normal speed and as consecutive frames. Check provider policies and the behavior of public macOS window APIs.
2. Build and exercise the monotonic transport, lyric importers, timing provenance and timestamp lookup before tuning animation.
3. Shape text with Core Text and implement clock-driven metal rendering. Tune the rolling lens, highlights, message cards and perimeter first.
4. Connect the renderer to a real demo score, local playback, explicit desktop integrations, nonactivating display panels and immersive presentation.
5. Build the studio, library, inspectors, menu bar and first-run setup. Expand the style library through the same renderer.
6. Run automated tests, inspect rendered frames and transitions, record the real studio and measure frame performance. Build an Apple Silicon application, generate a disk image and upload source and release assets.
