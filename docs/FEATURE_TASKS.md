# Feature tasks

Reference: Instagram Edits 460.0.0.48.74 on Android, inspected on the emulator on 2026-12-25. Instagram-linked features are left out (see the end).

**Source:** `S` = seen in the running app (label or panel). `W` = from web articles only. `R` = your requirement, not in Edits. `+` = our addition.
**Phase** refers to [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md). Only a control's existence was checked for most `S` rows, not every option inside it.

## 1. Projects and media

- [x] P1 Project list: create, rename, sort, delete (S); duplicate (+)
- [x] P1 Import video and photos: multi-select, ordered, from gallery or files (S)
- [x] P1 Work with Android limited media access (S). The system photo picker needs no access at all
- [x] P8 Preview proxies, made in the background, off by default, never used for export (S). The preview says "Proxy" where it shows one
- [x] P8 Back up one or all projects to a file, and restore them, with chats and undo (+)
- [x] P1 Autosave and crash recovery (+). Nothing to relink: media is copied into the project
- [x] P1 Project settings: aspect ratio 9:16, 3:4, 1:1, 16:9 (S); 4:5, custom (+)
- [x] P1 Frame rate 24, 30, 60 (S); 23.976, 25, 29.97, 50, 59.94 (+)
- [x] P7 Camera button (S). Opens the phone's whole camera app, then offers the newest recordings. No camera screen of our own
- [x] Pictures of the projects, shown as a grid, a list or large tiles
- [x] Tiles show what is going on in a project: AI, export or a smart tool with its progress, and how it ended
- [x] Exports and smart tools go on in the background while another project is open
- [x] Settings for the whole app: storage, backups, Auto Edit, smart tools, preview copies, version
- [x] Storage: what the app and each project take, deleting projects, preview copies and temporary files

## 2. Timeline editing

- [x] P1 Fixed centre playhead, scrolling timeline, pinch zoom, time ruler (S)
- [x] P1 Main track plus stacked overlay, audio and text tracks (S); track lock and hide (+)
- [x] P8 Empty tracks of either kind, tracks in another order, and every clip can be dragged to another or a new track (+)
- [x] P8 One Media tool in the toolbar with a grid for gallery, camera, files, voice, sounds and YouTube
- [x] Photos from the web in the Media tool, with filters for free to reuse, no background, large and shape (owner, 2027-01-02)
- [x] P9 Layers and AI tools are panels with tabs, like Adjust and Colour; Timeline stays at the left of the toolbar; scopes need no selected clip
- [x] P1 Trim handles, split, delete, duplicate, copy, paste, reorder (S)
- [x] P1 Undo and redo, saved with the project (S; persistence +)
- [x] P1 Snapping toggle, frame display toggle, guides toggle (S)
- [x] P1 Linked edits: visual or audio clips follow main-track changes (S)
- [x] P2 Multi-select (S)
- [x] P2 Slip (S); ripple, roll and slide trims (+)
- [x] P2 Freeze frame, reverse (S)
- [x] P2 Speed: constant and curve (S)
- [x] P8 Smooth slow motion: makes the pictures between the frames (+)
- [x] P2 Named, coloured markers (+), on the timeline or on a clip
- [x] P7 Reorderable toolbar and tool search (S)
- [x] P7 Large picture to watch, by an arrow or a swipe, with a one-row timeline (S)

## 3. Multiple timelines (R)

Edits has only "Add version" in the project menu (S).

- [x] P1 Many timelines per project, sharing one media pool
- [x] P1 Create empty, clone, rename, reorder, delete with undo
- [x] P1 Timeline tabs; each keeps its own playhead, zoom, aspect ratio and frame rate
- [x] P2 Copy and paste clips between timelines
- [x] Icons on the parts of the panels; double tap resets a slider
- [x] Paste only the adjustments of a copied clip onto one or several clips, choosing which kinds; also a command for the AI
- [x] P2 Reframe a clone to another aspect ratio: change the shape, then fit or fill all pictures in one step
- [x] P7 Nested timelines (compound clips), with cycle detection. They cannot play backwards, and empty parts are black, not see-through
- [x] P7 Compare two timelines: hold the other one's tab

## 4. Transform and compositing

- [x] P2 On-canvas move, scale, rotate; crop; mirror (S)
- [x] P2 Overlay clips (S); opacity and blend modes (+)
- [x] P2 Keyframes on every animatable value (S for the button); easing editor (+)
- [x] P2 Transitions between clips (W); 27 kinds, among them whip, zoom, spin and glitch (+)
- [x] P4 Masks (S), also on colour layers (+)
- [x] P8 Heart, star and hand-drawn masks (+)
- [x] P8 Selections: parts of a clip (a shape, a drawn line, the people or the background) with colours and effects of their own (+)
- [x] P4 Green screen (S)
- [x] Every clip can appear and leave with the transitions' own movements; perspective, turn in space, and 10 more ways of blending (owner, 2027-01-01)
- [x] Round corners for clips, with keyframes (owner, 2027-01-02)
- [x] P7 Cutout of people (S), on the phone (ADR 0007). Tried with a real person: clean edges, no flicker. Someone behind stays visible while they touch the outline of the main person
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
- [x] Match a photo: a clip gets the light and colours of a photo from the gallery or files, by setting the app's own sliders and wheels (owner, 2026-12-28)
- [ ] Match a photo with a small AI model on the phone, as a second way next to the sliders, so that users can choose (owner, 2026-12-28: pending). Found so far, on 2026-12-28:
  - SA-LUT (ICCV 2025): 208 MB, and GitHub does not recognise its licence. Read the licence before use
  - NLUT: its README says MIT; its code needs CUDA, so it must be converted, and the paper's way of adapting to each photo checked for speed on a phone
  - Neural Preset: CC BY-NC-SA, so not usable in a GPL app
  - To decide: how the user chooses between both ways. The download and the grey card on phones that cannot run it can work as for the other small models (section 12)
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
- [x] Volume as a line with nodes over the sound (owner, 2027-01-01)

### YouTube audio search (R)

- [x] P5 Search with thumbnail, title, channel, duration
- [x] P5 Preview before import
- [x] P5 Import with progress and cancel; best audio stream, no needless re-encode
- [x] P5 Pick a section before adding it to the timeline
- [x] A page of its own plays the sound together with the open timeline: one Play button, both can be moved together or alone, trimming, other tracks muted, volume (owner, 2027-01-01)
- [x] Videos too, with filters for HD, 4K, free to reuse and length, and a choice of size before adding (owner, 2027-01-01)
- [x] The AI can search YouTube and add from it (owner, 2027-01-01)
- [x] The AI can use every editing tool of the app: web photos, beats, loudness, silences, captions, automatic colour, style of a photo, scopes, colour picking, filters, text styles, fitting, export, model downloads (owner, 2027-01-02). Tried with a scripted AI, not with a real one
- [x] Media pool: all files of the project, where they are used, their facts, adding them again, removing unused ones. Files stay in it when clips go or edits are undone (owner, 2027-01-02)
- [x] Playlists for sounds to use again, in every project and for the AI; only where a sound is gets saved (owner, 2027-01-02)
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
- [x] P8 32 bundled fonts, for many Indian scripts, Arabic and others (+)
- [x] P8 Text effects for appearing and leaving, each with its length; words that light up as they are said (S)

## 8. Export

- [x] P1 HD, 2K, 4K (S); starts at the size of the footage (+)
- [x] P1 Save to gallery and share sheet, no watermark
- [x] P1 Background export with progress and cancel
- [x] P3 10-bit HEVC and HDR: reads HLG and HDR10 (PQ), exports HLG. Dolby Vision from the Find X9 is read as HLG
- [x] P3 Codec and quality controls, with a warning before any downgrade
- [x] P3 Lossless copy for untouched single clips
- [x] P7 Batch export of several timelines
- [x] The export sheet shows the project's earlier exports that are still in the gallery, and plays them on the whole screen (owner, 2027-01-02). HDR playback not tried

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
- [x] P8 Claude with the user's own API key, without a computer (ADR 0009). Tried on the phone with a stand-in server, and with the real service only up to a rejected key
- [ ] P6 Internet access away from home through the Mac. Needs Tailscale on both devices
- [ ] P9 Other services with an API key, such as Gemini

## 10. Smart tools (P9)

On phones whose graphics chip cannot run the models, these are grey and say why when tapped (ADR 0010).

- [x] P9 Select any object by touching it, follow it through the clip, and use it as a mask or selection
- [x] P9 Background blur by depth, with a tap for what is sharp
- [x] P9 Remove an object from a video or photo: the background comes from other moments, and a model fills only what is never seen
- [x] P9 Less noise: videos on every phone, photos with a model
- [x] P9 Enlarge photos 2 or 4 times and videos 2 times
- [x] P9 The AI can use all of these. Tested without a real AI

## 11. Stabilisation and tracking (P10)

Measured on the Find X9 with made-up clips whose movement is known, and tried there by hand with such a clip.

- [x] Camera path, kept as a finding. At most 0.5 pixels off at 720p, also with a large thing moving in front. If one covers about a third of the picture, the first frames can be wrong
- [x] Stabilisation with a strength and "Tripod", without a new file. It shows how much is cut off. Shaking goes down to about 1% or less, with 6 to 8% larger pictures in the test
- [ ] Look at a real walking shot by eye
- [x] Rolling shutter: pictures that lean during fast turns are straightened together with the stabilisation, as one value for the whole clip
- [x] Attach to an object: place, and size if wanted, as few ordinary keyframes. Also while the object is partly outside the picture
- [x] Attach to a place in the scene, from the camera path
- [x] Keep a person or thing in the middle, also to turn wide clips into upright ones
- [x] Blur or pixelate a followed face or number plate in one step
- [x] AI tools for all of these. Tested without a real AI
- [ ] Gyro stabilisation, for files that contain gyro data (GoPro, Sony, Insta360, DJI). The Find X9 writes no motion track into its recordings (checked on 2026-12-28 with a 4K recording of its camera app), so this needs a file from such a camera. Pending until there is one (owner, 2026-12-28). Gyroflow's code is GPL too; check its licence first

After changing the stabilisation of a clip, attach things to it again: their keyframes stay as they were.

## 12. More small models (P9)

Where there is a quick way too, the user chooses between both. Tools that a phone cannot use are grey and say why when tapped.

- [x] Brighten dark clips (CPGA-Net), remove haze (DehazeFormer), each fully or half as much
- [x] Clean speech (CMGAN) next to the quick noise removal, and separate speech, music and effects (TIGER-DnR)
- [x] Hair, skin and clothes as ready selections for grading (Selfie multiclass). They cannot be erased
- [x] Better made-up frames for slow motion (RIFE) next to the quick way
- [x] Finer edges when cutting out people (MODNet) next to the quick way
- [x] The AI can use all of these. Tested without a real AI

## Left out on purpose

On-device AI such as Gemini Nano (owner, 2026-12-28).

Instagram posting, Insights, Inspiration, Ideas, Links, Instagram's music catalogue, template settings. **Restyle** (cloud generative AI) is also out unless you want a paid model behind it.
