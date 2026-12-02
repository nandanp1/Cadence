# Cadence

Cadence turns a timed lyric score into a native Mac motion graphic. Its Fisheye Visual style rolls type around a curved lens and stamps the sung word onto a colored strip. Native Conversation builds a thread of expanding messages, illustrated route maps and media cards from the same score.

## Watch Cadence

### Drake · Controlla

Turn on sound to hear three passages from the *Views* album recording. Each clip follows the word timestamps for its own passage. [Full track on Spotify](https://open.spotify.com/track/06Tan5mYzzKmbkP8WwHq4y) · [Timing source](https://lrclib.net/api/get/22631)

#### Fisheye Visual · title refrain

At **0:50.430**, the red highlight catches each repetition as it rolls into view.

https://github.com/user-attachments/assets/ee89c23a-da9e-4bd1-9664-0d1cb2202137

#### Native Conversation · opening verse

At **0:28.100**, typing dots anticipate a question. The reply arrives in a blue bubble as its words are sung.

[Watch Native Conversation with sound (MP4)](QA/Examples/controlla-native-conversation.mp4)

#### Fisheye · later verse

At **2:19.470**, a quick run of words gives way to a held note. Plain Fisheye carries the passage entirely through type.

[Watch Fisheye with sound (MP4)](QA/Examples/controlla-fisheye-verse.mp4)

### After Hours

These two clips use the original Cadence demo recording.

#### Fisheye Visual

As the refrain begins, the words roll around the lens and the red strip catches each one on its cue.

https://github.com/user-attachments/assets/45950551-4950-49c9-a7b3-391932f61dd7

#### Native Conversation

Watch the typing dots give way to a message, a station map and a call card as the lyrics unfold.

https://github.com/user-attachments/assets/790833b4-0557-4c37-b0f8-fb9685cf071c

<details>
<summary>Watch the styles switch inside the Mac app</summary>

https://github.com/user-attachments/assets/e9fc63ca-aca0-4015-b509-eb6dfdfe3099

</details>

Watch a silent loop of [Fisheye Visual](QA/Examples/fisheye-visual.gif) or [Native Conversation](QA/Examples/native-conversation.gif).

[Download Cadence for Apple Silicon](https://github.com/nandanp1/Cadence/releases/latest)

## Run Cadence

Cadence targets Apple Silicon and macOS 15 or later. Open the disk image and drag Cadence to Applications, or open the locally built app in `dist/Cadence.app`. The release is ad-hoc signed. macOS may ask for approval to open a downloaded copy. The project builds directly in Xcode if you prefer to sign it locally.

The studio opens on **After Hours**, an original 40-second recording with 55 authored word cues. It starts playing muted. Click the speaker in the transport to hear it. The inline setup in the sidebar lets you choose a source, starting style and display. You can skip setup and reopen it from the menu bar.

- **Use your own music.** Choose Playback → Local Audio and select one or more files. Cadence reads supported audio metadata and looks for a lyric file beside the recording. You can also import a score or use a matching LRCLIB result. Switch off remote lookup in Playback to keep that workflow offline.
- **Follow Spotify.** Play a song in Spotify Desktop, select **Spotify Desktop** in Cadence and allow macOS Automation if prompted. Cadence matches the song on LRCLIB and follows Spotify when you pause, seek or change tracks. **File → Import lyrics…** saves your own score for that Spotify recording and takes priority on later plays. You can turn off automatic lookup in **Playback** and use imports alone.
- **Check timing.** Click the synchronization label in the preview to read the score. Click a timed line to seek there. A positive timing offset advances the visual. For a line-timed or plain score, enable estimated timings for that recording if you want per-word movement.
- **Design a look.** Browse Style library and hover a tile for a moving preview. Customize opens typography, motion, lighting and display controls. Save a named preset to recall the complete look, or use the heart to keep a style in Favorites.
- **Present full screen.** Choose a monitor in Displays, then click the preview’s expand button or choose **Playback → Present full screen** (⇧⌘Return). The lyrics fill their own macOS Space with an opaque background and stay visible when paused. Press **Escape** to return.
- **Present on the desktop.** **Apply to desktop** places a click-through overlay on the selected monitor. Choose Wallpaper to show the desktop behind the lyrics. Enable Float above other windows to bring the overlay forward. Apply again after editing a look to update that display.
- **Leave it running.** Closing the studio keeps the menu bar controls and applied displays available. Quit Cadence ends playback and closes presentations.

## Playback and timing

| Source | Behavior |
| --- | --- |
| Bundled demo | Offline score, original recording and artwork, seek, repeat, mute and volume |
| Local audio | AVFoundation decoding, ordered queue, artwork, local FFT and transient analysis, imported scores and optional lookup |
| Music for macOS | Explicit connection to an already-running Music process, using its published scripting interface for eligible local, unprotected files. Mac Automation permission is required. |
| Spotify Desktop | macOS Automation supplies the track identity, playhead, play state and transport controls. A timed score from LRCLIB or an imported file drives the studio, desktop overlay and immersive view. |

Spotify plays the audio. Cadence looks up lyrics independently using song title, artist, album and duration. Different edits can have different scores. The timing badge shows the precision available for the matched recording. For genuine word-by-word motion, use a score with word timestamps, such as Enhanced LRC, word-timed TTML or Lyricsfile YAML. Standard LRC follows whole lines. [LRCLIB API](https://lrclib.net/docs.txt)

The parser supports Lyricsfile 1.0 YAML, Enhanced LRC, standard LRC, timed TTML and plain text. Cadence distinguishes authored word cues, multi-word segments, line timing, mixed coverage, estimated timing, unsynchronized text and instrumental tracks. Source diagnostics show clock correction separately from score provenance. A small clock residual measures transport consistency. The lyric author's timing error cannot be inferred from that measurement.

## Style library

![Production shader contact sheet](QA/Renderer/styles.jpg)

| Family | Styles |
| --- | --- |
| Core | Fisheye Visual, Fisheye, Native Conversation, Ship, Visual, Codestyle, Codestyle Visual, Branches, Web, Constellation, Transactions, Maps, Notifications |
| Additional themes | Editorial, Liquid Chrome, Elastic Type, Minimal Cinema, Glass, Comic Motion, Tunnel, Collage, Orbital |
| Auto Director | Selects compatible treatments at phrase boundaries using repeated hooks, phrasing, rests, word density and sustained notes. The edit plan is reproducible after a seek. |

Edge lighting has six palettes and can run on its own. Gallery tiles, desktop panels and the main preview use the same Core Text and Metal renderer.

## Build and verify

Use Xcode 16 or newer with a Swift 6 compiler and macOS 15 SDK or later. This build was exercised with Xcode 26.4. Open `Cadence.xcodeproj` and run the shared **Cadence** scheme. Swift Package Manager downloads the pinned Yams dependency on the first source build. The packaged app runs without developer tools or package downloads.

```sh
Scripts/test.sh
Scripts/build.sh Release
Scripts/package.sh
```

The scripts produce `dist/Cadence.app`, `dist/Cadence-AppleSilicon.dmg` and a SHA-256 checksum. The checked-in Xcode project is ready to build. If you change the source-file list or build phases, regenerate it with `xcodegen generate`.

```sh
Scripts/render-qa.sh
Scripts/build.sh Debug
Scripts/capture-studio.sh build/DerivedData/Build/Products/Debug/Cadence.app
```

The GPU harness writes stills, a transition strip and measurements. FFmpeg assembles the frame sheets and muxes the original demo audio with the studio capture. ScreenCaptureKit captures Cadence's own window. Both capture and live window profiling require a logged-in graphical session.

## Engineering and verification

- [Architecture and data flow](Docs/Architecture.md)
- [Rendering, choreography and texture caches](Docs/Motion.md)
- [Source integrations, service policies and playback tests](Docs/Integrations.md)
- [Visual comparison and known limits](Docs/Validation.md)
- [Live studio CPU observations](QA/profile.md), [presentation timing](QA/window-frames.md) and [offscreen GPU measurements](QA/Renderer/renderer-metrics.md)
- [Frame-by-frame Fisheye transition](QA/Renderer/transition.png)
