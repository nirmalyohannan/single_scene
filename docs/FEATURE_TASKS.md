# Feature tasks

Reference: Instagram Edits 460.0.0.48.74 on Android, inspected on the emulator on 2026-12-25. Instagram-linked features are left out (see the end).

**Source:** `S` = seen in the running app (label or panel). `W` = from web articles only. `R` = your requirement, not in Edits. `+` = our addition.
**Phase** refers to [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md). Only a control's existence was checked for most `S` rows, not every option inside it.

## 1. Projects and media

- [x] P1 Project list: create, rename, sort, delete (S); duplicate (+)
- [x] P1 Import video and photos: multi-select, ordered, from gallery or files (S)
- [x] P1 Work with Android limited media access (S). The system photo picker needs no access at all
- [ ] P1 Background preview proxies, skippable, never used for export (S: "Optimizing media… / Skip"). Not built: the Find X9 plays three 4K60 clips at once without them
- [x] P1 Autosave and crash recovery (+). Nothing to relink: media is copied into the project
- [x] P1 Project settings: aspect ratio 9:16, 3:4, 1:1, 16:9 (S); 4:5, custom (+)
- [x] P1 Frame rate 24, 30, 60 (S); 23.976, 25, 29.97, 50, 59.94 (+)
- [x] P7 Camera button (S). Opens the phone's whole camera app, then offers the newest recordings. No camera screen of our own

## 2. Timeline editing

- [x] P1 Fixed centre playhead, scrolling timeline, pinch zoom, time ruler (S)
- [x] P1 Main track plus stacked overlay, audio and text tracks (S); track lock and hide (+)
- [x] P1 Trim handles, split, delete, duplicate, copy, paste, reorder (S)
- [x] P1 Undo and redo, saved with the project (S; persistence +)
- [x] P1 Snapping toggle, frame display toggle, guides toggle (S)
- [x] P1 Linked edits: visual or audio clips follow main-track changes (S)
- [x] P2 Multi-select (S)
- [x] P2 Slip (S); ripple, roll and slide trims (+)
- [x] P2 Freeze frame, reverse (S)
- [x] P2 Speed: constant and curve (S)
- [x] P2 Named, coloured markers (+)
- [x] P7 Reorderable toolbar and tool search (S)
- [x] P7 Large picture to watch, by an arrow or a swipe, with a one-row timeline (S)

## 3. Multiple timelines (R)

Edits has only "Add version" in the project menu (S).

- [x] P1 Many timelines per project, sharing one media pool
- [x] P1 Create empty, clone, rename, reorder, delete with undo
- [x] P1 Timeline tabs; each keeps its own playhead, zoom, aspect ratio and frame rate
- [x] P2 Copy and paste clips between timelines
- [x] P2 Reframe a clone to another aspect ratio: change the shape, then fit or fill all pictures in one step
- [x] P7 Nested timelines (compound clips), with cycle detection. They cannot play backwards, and empty parts are black, not see-through
- [x] P7 Compare two timelines: hold the other one's tab

## 4. Transform and compositing

- [x] P2 On-canvas move, scale, rotate; crop; mirror (S)
- [x] P2 Overlay clips (S); opacity and blend modes (+)
- [x] P2 Keyframes on every animatable value (S for the button); easing editor (+)
- [x] P2 Transitions between clips (W)
- [x] P4 Masks (S), also on colour layers (+)
- [x] P4 Green screen (S)
- [ ] P7 Cutout: on-device subject segmentation (S). Built for people only (ADR 0007), and tested with a drawn person. To check with a real person
- [x] P4 Effects (S), 11 to start with: blur, glow, pixels, wave, glitch, colour split, screen lines, grain, flicker, shake, pulse

## 5. Colour grading

- [x] P3 Adjust: auto, brightness, contrast, highlights, shadows (S); exposure, whites, blacks, saturation, vibrance (+, the lower part of this panel was not captured)
- [x] P3 White balance: temperature, tint (S)
- [x] P3 HSL: 8 colours × hue, saturation, luminance (S)
- [x] P3 Style: sharpen, vignette, fade, noise reduction (S)
- [x] P3 Colour wheels: global plus more to the right (S); lift, gamma, gain, offset (+)
- [x] P3 Curves: master, R, G, B (S)
- [x] P3 Apply to all, save adjustment, saved presets (S)
- [x] P3 Filters with strength (S)
- [x] P3 `.cube` LUT import, 1D and 3D (W for the Mac app; mobile not confirmed)
- [x] P3 Log to Rec.709 conversion (W): O-Log, O-Log2, Apple Log, S-Log3, V-Log, C-Log3, F-Log, F-Log2, N-Log, LogC3, LogC4. O-Log checked with a recording from the Find X9, the others with their published formulas only
- [x] P3 Copy grade; before/after; adjustment layer (+)
- [x] P3 Scopes: histogram, waveform, parade, vectorscope (+)
- [x] P7 Secondary grading: qualifiers and masked grades (+). A range of hue, saturation and light on any clip; a colour layer adds a second grade, also with a mask

## 6. Audio

- [x] P2 Clip volume, track mute, fades, extract audio (S)
- [x] P2 Import audio from files (S)
- [x] P2 Voice-over recording (S)
- [x] P2 Waveforms (W)
- [x] P4 Beat markers and snap to beat (W)
- [x] P4 Audio FX (S); noise reduction, ducking, loudness normalisation (+)
- [x] P4 Sound FX library (S); 12 sounds made by `tool/make_sounds.py`, so no licence is needed
- [x] P4 Cut silences (S)

### YouTube audio search (R)

- [x] P5 Search with thumbnail, title, channel, duration
- [x] P5 Preview before import
- [x] P5 Import with progress and cancel; best audio stream, no needless re-encode
- [x] P5 Pick a section before adding it to the timeline; a tap opens the sheet and plays
- [x] P5 Delete fetched sounds that were not added
- [x] P5 Store source URL, title and channel with the media item
- [x] P5 Update the extractor without an app release
- [x] P5 Clear errors for blocked, age-restricted or region-locked items. Only a missing video was tried for real; the rest are matched by their text
- [x] P5 Fallback through the Mac bridge, when the phone fails and the bridge runs

## 7. Text and graphics

- [x] P4 Text: font, colour, alignment, animation, background, apply to track (S)
- [x] P4 Automatic captions (S), on-device; editable transcript (+). Uses the phone's own speech model; the Find X9 has only Indian English
- [x] P4 SRT and WebVTT import, SRT export (+)
- [x] P4 Stickers and doodles (S)
- [x] P4 Custom font import (W for the Mac app)

## 8. Export

- [x] P1 HD, 2K, 4K (S); starts at the size of the footage (+)
- [x] P1 Save to gallery and share sheet, no watermark
- [x] P1 Background export with progress and cancel
- [x] P3 10-bit HEVC and HDR: reads HLG and HDR10 (PQ), exports HLG. Dolby Vision from the Find X9 is read as HLG
- [x] P3 Codec and quality controls, with a warning before any downgrade
- [x] P3 Lossless copy for untouched single clips
- [x] P7 Batch export of several timelines

## 9. AI editing (R)

- [x] P6 Mac bridge: pairing by QR, reconnect, status
- [x] P6 Providers: Claude Code CLI, Antigravity CLI (`agy`)
- [x] P6 MCP server for desktop AI apps that support it
- [x] P6 Chat screen per project: streaming, stop, tool activity
- [x] P6 Chat history per project; resume later
- [x] P6 AI can see and hear: contact sheets of clips and timelines, rendered frames, transcript, beats. Without scopes: it judges colour from the pictures
- [x] P6 AI edits a cloned timeline by default; one undo reverts a whole turn
- [x] P6 Foreground service with notification, progress and Stop
- [x] P6 Any file in a chat, which the AI can open or use in the project, and ready-made instructions by category
- [x] P6 Changing AI or model within a chat, and back, without losing what was said
- [x] P6 Settings: computer, AI, model and effort
- [x] P6 Moving border and badge on the timeline and project the AI works on
- [x] P6 No leftovers: conversations on the Mac are deleted with the chat or after 30 days, logs daily
- [x] P6 Mac app with a menu bar icon: status, phones, running jobs with Stop, AI usage and plan limits, start at login
- [x] P6 Several phones at one Mac at the same time
- [ ] P6 Internet access away from home

## Left out on purpose

Instagram posting, Insights, Inspiration, Ideas, Links, Instagram's music catalogue, template settings. **Restyle** (cloud generative AI) is also out unless you want a paid model behind it.
