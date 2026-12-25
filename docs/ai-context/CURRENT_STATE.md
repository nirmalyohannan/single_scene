# Current State

> **Last updated:** 2026-12-25 · **Observed at commit:** `no-git` · **Updated by:** init

## Snapshot

The app has a project list and an editor: import, preview, trim, split, reorder, speed, volume, undo, several timelines, autosave and SDR export. It uses `scene_core` and the Kotlin engine. AI chat works through the Mac bridge, also with the app closed. YouTube audio is not connected yet.

## Current focus

Phase 2, then every phase in order. The owner postponed everything that needs the Find X9. Source: owner's instructions, 2026-12-25.

## Verified in this session

- Instagram Edits 460.0.0.48.74 inspected on the emulator; nothing exported or posted. A two-clip draft, "untitled project", remains in it.
- Media3 `DefaultVideoCompositor` rejects HDR input (release branch source).
- yt-dlp 2025.01.12 cannot list YouTube audio formats; 2026.12.12 with Node.js can.
- Spike 2 on the Mac: `claude` 2.1.358 and `agy` 1.6.4 edited a toy project through the bridge, resumed a conversation and could not run a shell command.

- Spike 1, SDR part, on the emulator: two layers with a colour change exported at VMAF 98.1 against an ffmpeg reference. The emulator's driver decodes BT.709 video with the BT.601 matrix, so the engine reads raw YUV and converts it itself.

- Spike 4 on the emulator: `youtubedl-android` 0.18.1 updated itself to yt-dlp 2026.12.12, searched, and fetched the first 10 KB of an AAC stream. Fetching took 34 s there, so the UI needs clear progress.

- Editor on the emulator: two clips imported with the system photo picker, played, split, one timeline cloned and edited without changing the original, and the project unchanged after a force stop. An HD export was saved to the gallery: 26 frames, BT.709, with sound.
- Also on the emulator: trim with undo, reorder by long press, move a clip to an overlay track, change shape and frame rate.
- Exports finished with the screen off, and after the app was removed from recents: 288 of 288 frames each. Cancel in the notification stops an export.
- Audio imported from the file browser, leaving the original in place. Undo and redo work after the app is killed and reopened.
- Spike 3 on the emulator: with the app removed from recents and the screen locked, a scripted AI made 15 of 15 edits through the real bridge, and the chat was saved.
- Transforms, crop, mirror, blend modes, keyframes, sound fades and transitions: pixel and sound tests on the emulator. By hand: dragging a clip on the preview, adding a keyframe, adding a slide transition, reversing a clip, a speed curve, freezing a frame, filters, a wheel, a curve, two scopes, importing a `.cube` file, adding, styling and dragging text, a colour layer, Auto, picking a green screen's colour, dragging a circle mask, the effects blur, pixels, glitch and colour split, marking beats, cutting silences, adding a sound effect, playing with noise removal, ducking and echo on, drawing, a sticker, a drawing that appears as if drawn, an own font, one real Claude request from the app (split, reverse and dissolve on a copy, 8 s), adding a marker, deleting two marked clips and undoing it, recording a voice-over (the emulator has no real microphone, so timing against the picture is unmeasured).
- The emulator has no encoder for 2K or 4K portrait. The app checks the encoders first and disables sizes the device cannot export.
- Android reports partly tagged video with internal colour codes, such as 71 for a BT.709 matrix with unknown primaries. `VideoReader` decodes them; ignoring them shifts colours.
- `tool/check_export.sh`: 51 engine tests pass and 1 is skipped (speech, no model on the emulator), VMAF 97.7.

## Postponed until the Find X9 is available

- 2K and 4K export, preview smoothness (also with blur and glow, which draw several extra passes, and with pitch and noise tools on several clips, which took 28% of one clip's playing time on the emulator), and whether preview proxies are needed.
- 10-bit and HDR video. The emulator lacks `GL_EXT_YUV_target`; the engine rejects 10-bit input for now.
- A zero-copy decode path for 4K. The current path copies each frame through memory.
- Background AI work for an hour: `dart run test/endurance.dart 3600 <computer address>` in `packages/scene_bridge/`. Also over Tailscale.
- Scanning the pairing code with the phone's camera.
- Full-length YouTube audio import and its speed.
- Captions from speech: whether the phone has an on-device model that accepts a file, which languages, and whether the word times are right. `SpeechTest` checks this.

## Not verified

- The app with the real `agy`. The bridge was tested with it, and the app with the real `claude`.
- Clips on other tracks following main-track edits, by hand in the app. The commands have tests.

- Pinch and turn on the preview, and most sliders of the Adjust panel, by hand.
- Pinch zoom, speed, volume, snapping, paste, track menus and project duplication by hand in the app. Their logic has tests, except pinch zoom.
- A green screen with real footage: only a made-up clip was tried.
- How the sound tools and the 12 sound effects sound to a person: they were only measured, with made-up signals. This includes noise removal on a real recording.
- Beats with real music: only made-up onsets in tests and a drum loop by hand.
- Edits effects, filters and transitions panels in detail.

## Next steps

1. Leftovers of Phase 2: a touch control for sliding a clip (`clip_slide` exists for the AI), moving several clips at once, reframing a whole clone in one step.
2. Rest of Phase 3: built-in log conversions (a `.cube` file does it now), 10-bit and HDR (needs the phone).
   Phase 4 has begun: text and subtitle files are done, and captions from speech are built but never ran with a real model (see the Find X9 list); masks, green screen and effects are done; beats, cutting silences, sound tools, drawing, stickers and own fonts are done. Next: the Phase 3 leftovers above, then Phase 5 (YouTube audio).
2. Small Phase 1 leftovers: custom sizes, share after export, frame numbers, guides. Relinking is low priority because media is copied into the project.

## Handover history

None yet.
