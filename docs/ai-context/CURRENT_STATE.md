# Current State

> **Last updated:** 2026-12-25 · **Observed at commit:** `no-git` · **Updated by:** init

## Snapshot

The app has a project list and an editor: import, preview, trim, split, reorder, speed, volume, undo, several timelines, autosave and SDR export. It uses `scene_core` and the Kotlin engine. The AI bridge and YouTube audio are not connected to it yet.

## Current focus

Phase 1, then every phase in order. Source: owner's instruction, 2026-12-25.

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
- The emulator has no encoder for 2K or 4K portrait. The app checks the encoders first and disables sizes the device cannot export.
- Android reports partly tagged video with internal colour codes, such as 71 for a BT.709 matrix with unknown primaries. `VideoReader` decodes them; ignoring them shifts colours.
- `tool/check_export.sh`: 8 engine tests pass, VMAF 97.7.

## Not verified

- Clips on other tracks following main-track edits, by hand in the app. The commands have tests.

- 10-bit and HDR video. The emulator lacks `GL_EXT_YUV_target`; the engine rejects 10-bit input for now.
- A zero-copy decode path for 4K on the phone. The current path copies each frame through memory.
- Pinch zoom, speed, volume, snapping, paste, track menus and project duplication by hand in the app. Their logic has tests, except pinch zoom.
- Smoothness of preview playback; the emulator decodes in software.

- The AI loop with the real app as the phone, and over Tailscale.
- Full-length YouTube audio import and its speed on a real phone.
- Rendering performance, HDR export and hour-long background work on a real phone.
- Edits effects, filters and transitions panels in detail.

## Next steps

1. Rest of Phase 1: preview proxies, best decided after measuring the Find X9. Relinking is low priority because media is copied into the project.
2. Spike 3: keep the AI connection alive in a foreground service with the app closed. `AppEngine` already keeps the Flutter engine outside the screen.
3. Keep phone-only checks, including 4K export, pending until the Oppo Find X9 is connected.

## Handover history

None yet.
