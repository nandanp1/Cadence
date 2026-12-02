# The motion renderer

`CadenceSurface` hosts an `MTKView`. The studio, gallery, overlays and immersive presentations use the same draw function. Each view receives a score, style, resolved display preferences and a closure that samples the playback clock. Cache keys include the score identity. Seeking, looping and switching displays can reconstruct a frame from its timestamp without replaying earlier animation.

## Coordinates and type

The camera fits a 1000 × 620 design area inside the target. Drawing coordinates are centered and increase downward. Metal rasterizes into a premultiplied BGRA8 drawable at the view's backing resolution. Text measurements come from Core Text. The shared texture cache stores shaped text runs, with fallback fonts, image bounds and advances, at a nominal 144 pixels per em. Complex writing systems stay in shaped runs. Elastic Type and Collage can cut supported Latin text into individually animated pieces.

The lens projects each shaped word onto a 24 × 8 mesh. The vertex shader changes cylindrical height, advances, curvature, tilt, shear and stretch as the word rolls toward the viewer. The fragment shader handles the text mask, directional blur, circle-of-confusion samples, material finish and premultiplied coverage. The GPU compiles the bundled MSL during initialization. Metal resources and typography caches are shared across views.

## Fisheye timing

For a line-timed score, the lens carries the whole phrase. Core Text wraps long lines before they reach the mesh. A single colored block follows the active phrase, adjacent lines turn toward or away from the viewer and explicit instrumental gaps leave the stage empty. Word-timed and estimated scores use the word conveyor. [Example of the line-timed renderer](../QA/Renderer/fisheye-lines.png)

The local Fisheye reference shows a red stamp below a magnified word, an upper perspective fold and short upward smears. The transition inspection used adjacent frames around 3 seconds in the 25-second clip. Cadence uses a continuous drum coordinate. Anticipation starts up to 95 ms before the next timestamp and advances 40 percent of the distance. The remaining travel begins precisely on the next timestamp. The new active stamp is visible during that travel. A sustained terminal word can expand into a single-word composition, then return to its slot.

During a short breath, the drum continues turning and its stamp extinguishes. A longer instrumental rest fades to the background. A line-only score presents the complete line. Untimed text has a static excerpt. The score's timing provenance remains available to the studio.

## Conversation and spatial effects

The 12-second reference clip pairs a route preview with a growing conversation. Cadence compiles neighboring lines into message phrases using punctuation, continuity, first-person phrasing and question-response cues. The word count at the current time determines wrapping, reveal, target size and scrolling. Bubble outlines include the tail in a single distance function so older translucent messages fade uniformly. Wrapping results are cached by phrase, reveal count and tracking.

A phrase dictionary uses complete token and multi-word matches. Illustrated media cards use local vectors and synthetic layouts. The map has three adjoining grids, block plots, park areas, an arterial and an animated route. No coordinates, recipient identities or external data services are involved.

The lighting pass draws screen-space distance fields, traveling segments and inward falloff. It receives display geometry, color presets and one audio or lyric envelope. A lighting-only pass preserves transparency in the center. The renderer uses the selected screen's safe areas when the view covers the panel.

## Verification

Run `Scripts/render-qa.sh` to compile a standalone host, render the bundled demonstration through the production GPU path, verify seek reconstruction, and render portrait, ultrawide and transparent targets. The command writes samples and timings under `QA/Renderer`. With FFmpeg available it also produces a transition contact sheet and a sheet covering all styles. The timing report distinguishes CPU command submission from completed GPU work. Real window composition and display presentation add overhead.

The main rendering files are `Stage.swift` for GPU setup and drawing primitives, `CadenceShaders.metal` for projection and compositing, `MotionDirector.swift` for the compiled score, `Fisheye.swift` for the rolling lens, and `Conversation.swift` for message layout. `AutoSequence.swift` builds the section-level shot plan. Other style families share these primitives.
