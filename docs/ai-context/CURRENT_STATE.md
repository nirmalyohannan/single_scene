# Current State

> **Last updated:** 2026-12-25 · **Observed at commit:** `no-git` · **Updated by:** init

## Snapshot

The app screen is still the Flutter template. `scene_core`, `scene_bridge` and a first media engine exist and are tested; the app does not use them yet.

## Current focus

Phase 0, then every phase in order. Source: owner's instruction, 2026-12-25.

## Verified in this session

- Instagram Edits 460.0.0.48.74 inspected on the emulator; nothing exported or posted. A two-clip draft, "untitled project", remains in it.
- Media3 `DefaultVideoCompositor` rejects HDR input (release branch source).
- yt-dlp 2025.01.12 cannot list YouTube audio formats; 2026.12.12 with Node.js can.
- Spike 2 on the Mac: `claude` 2.1.358 and `agy` 1.6.4 edited a toy project through the bridge, resumed a conversation and could not run a shell command.

- Spike 1, SDR part, on the emulator: two layers with a colour change exported at VMAF 98.1 against an ffmpeg reference. The emulator's driver decodes BT.709 video with the BT.601 matrix, so the engine reads raw YUV and converts it itself.

- Spike 4 on the emulator: `youtubedl-android` 0.18.1 updated itself to yt-dlp 2026.12.12, searched, and fetched the first 10 KB of an AAC stream. Fetching took 34 s there, so the UI needs clear progress.

## Not verified

- 10-bit and HDR video. The emulator lacks `GL_EXT_YUV_target`; the engine rejects 10-bit input for now.
- A zero-copy decode path for 4K on the phone. The current path copies each frame through memory.
- Rotated phone footage, which the engine does not handle yet.

- The AI loop with the real app as the phone, and over Tailscale.
- Full-length YouTube audio import and its speed on a real phone.
- Rendering performance, HDR export and hour-long background work on a real phone.
- Edits effects, filters and transitions panels in detail.

## Next steps

1. Spike 3: keep the AI connection alive in a foreground service with the app closed.
2. Keep phone-only checks pending until the Oppo Find X9 is connected.
3. Continue with Phase 1.

## Handover history

None yet.
