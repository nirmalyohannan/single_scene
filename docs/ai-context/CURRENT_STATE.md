# Current State

> **Last updated:** 2027-01-02 · **Observed at commit:** `4598ff5` and the commits after it · **Updated by:** Find X9 session

## Snapshot

The app has a project list and an editor: import, preview, trim, split, reorder, speed, volume, undo, several timelines, autosave and SDR export. It uses `scene_core` and the Kotlin engine. Auto Edit (AI) works through the Mac bridge, also with the app closed. YouTube audio can be searched, heard and imported.

## Current focus

Every phase in order. The Find X9 is available since 2026-12-26 and may be used for anything the tests need. Source: owner's instructions.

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

## Verified on the Find X9 (Android 17, 2026-12-26)

- All engine tests: 61, of which one only applies to phones without a speech model.
- Captions from speech: nearly every word of a made-up recording right, with good times, in 1.4 s. Only `en-IN` is installed.
- HLG, PQ and O-Log values come out exact. An HDR export is 10-bit HEVC with HLG labels and limited range, within 3 of 1023 levels.
- Speed with a 4K60 10-bit clip in a 1080p frame: about 13 ms for a middle frame, 22 ms for the slowest 5%; three such clips at once 25 ms. That is enough for 30 frames per second, but not always for 60. No proxies are needed for one or two clips.
- 4 s of 4K60 export in 3 to 4.5 s.
- Opening the next clip ahead of time took the pause at a cut from 455 to 32 ms. Giving the decoder more frames ahead made it no faster, so that was left out.
- `SpeedTest` and `ColorTest` write their numbers to `files/report.txt`, because the phone's log drops lines.
- By hand: exact copy (pictures identical bit for bit), Share opens the phone's list, O-Log chosen in the Colour panel, guide lines, 4K HDR export (HEVC Main10, HLG, 43 dB against the original on a noisy pattern).
- Recordings from its own camera: Dolby Vision (profile 8, HLG) and O-Log (BT.2020, full range, BT.709 transfer label) both play. The app's O-Log picture is within 0.003 of a calculation from the raw file, and has the hues of an SDR recording of the same scene. The O-Log2 curve would push its blacks below zero, so the phone records O-Log.
- YouTube: results in 3 s, sound after about 5 s, import at once after listening. YouTube refuses the quick way (yt-dlp's `visionos` client) now and then with error 403; it is tried twice, and then the slow way takes about 15 s more, for a JavaScript puzzle. yt-dlp's cache does not shorten it, and `skip=hls,dash` gained nothing.
- Android's `MediaPlayer` never starts YouTube's separate sound streams, so listening fetches the file first.
- `uiautomator` waits for animations to end, so do not time anything with it.
- ColorOS freezes the app about 20 s after the screen turns off, although its service and wake lock are active, and closes its connection. It was frozen after its card was swiped away; without the swipe this was not tried. It reconnects by itself when the screen turns on, and no edit was lost. With Android's battery exemption it is still frozen at times, but the next message from the computer wakes it within a second. The chat now asks for the exemption.
- An hour of background AI work, with the card swiped away and the screen off: 1800 of 1800 edits, none failed. The slowest took 69 s, while the app was frozen before it had the battery exemption. The rest ran with the exemption, over Wi-Fi, with the battery reported as unplugged. "AI" was `test/endurance.dart`.
- The chat's battery notice opens Android's question and goes away once allowed.
- Real AI runs on a made-up clip (2 s black, 4 s of a room with speech, 3 s colour bars) whose content was not told: Claude Code as a desktop app cut the useless parts and made a title from the speech in 26 s; in the phone's chat it brightened the room in 25 s; Antigravity cut the same parts in 75 s. All looked at `contact_sheet` or `view_frames` and `get_transcript`.
- `get_transcript` needs the microphone permission, because Android asks for it to use the speech model. The AI never triggers that question; the chat offers it.
- By hand: "Slide", dragging two marked sounds together (refused with a main-track clip among them), "Count in frames", a custom size, "Fill the frame" for the whole main track, and 4K exports of the camera's O-Log (SDR) and Dolby Vision (HLG, 10-bit) clips.
- `adb shell input draganddrop` does not hold long enough for our long press. Use `input motionevent` with a pause.
- Each `adb install` shows a prompt on the phone that must be accepted. The phone's "cursive" font is not the usual one.

## Phase 7

Built on 2026-12-26 ("Only people" is now called "Cut out"): exporting several timelines, comparing timelines, tool search and order, grading only some colours, nested timelines, the camera button, cutting people out.

- On the Find X9: 68 engine tests pass, and one does not apply because the phone has a speech model. Finding people takes 7 ms per frame.
- The camera button gave a 4K clip that was identical to the recording. The small camera that Android lends to apps (`ACTION_VIDEO_CAPTURE`, also used by `image_picker`) recorded only 640 × 480 there, so it is not used.
- By hand on the emulator only: picking a colour range by touch, a filter on that range, "Only people", tool search, nesting a timeline, holding a tab to compare, exporting two timelines. A nested timeline was 64 dB from its own export, with equal loudness.
- Texture unit 6 belongs to `FootageConverter`. Sharing it made HDR and log clips black; only `ColorTest` noticed, so run it after shader changes.

## Auto Edit, icons and sound sheet

Built on 2026-12-26, asked for by the owner after trying the app.

- Find X9: YouTube search in 3 s, a tapped song plays after about 6 s, added, and the cache folder empty afterwards. Bridge reached over Wi-Fi; a request with Claude, Haiku, low effort.
- Emulator, real AIs: Antigravity graded a copy after a photo reference; Claude (Haiku) described a video reference rightly, and added a title with a pop sound at the same moment. Deleting the chats removed both conversations from the Mac.
- `live_check.dart` passes with both AIs, including model, effort and deletion.
- The theme makes the icons of all icon buttons white. Filled ones need `onWhiteButton`.
- A method channel cannot return Kotlin's `Unit`; it crashes the app.

## Files in chats and changing AI

Built on 2026-12-26, asked for by the owner.

- Emulator, real AIs: Claude (Haiku) followed a text file, took a colour from a PDF, and used an attached song and `.cube` look. In the same chat Antigravity then knew what Claude did, and Claude knew what was only told to Antigravity. That was also after restarting the app and the bridge. Deleting the chat left no files of either conversation on the Mac.
- `live_check.dart` passes with both AIs, including another model within a conversation and a lost conversation.
- Find X9: `FilesTest` (PDF, Word, PowerPoint, Excel, zip) passes.
- `file_selector` reads whole files into memory, so large videos are picked with `MainActivity.pickFiles` instead. It is still used for subtitles, fonts and looks.

## Mac app

Built on 2026-12-26, asked for by the owner. Installed in `/Applications` on the owner's Mac.

- Tried on the Mac: it restarts a crashed bridge after 5 s, leaves nothing running after a quit or crash, and takes over when a Terminal copy ends. The question before quitting, Stop, the login switch and keeping the Mac awake work.
- The Find X9 connects and appears with its own name. The AI jobs were real (Claude Haiku and Antigravity), but came from a test program on the Mac, not from the phone.
- Two phones at once: in tests only.
- When an app enters the Dock while a full-screen app is in front, macOS moves its window to another desktop space. `DesktopApp.open()` fetches it.
- `agy` writes a log for each command unless told otherwise; `agy conversations list` shows only 20 unless given `--limit 0`.

## Settings, storage and work in the background

Built on 2026-12-28, asked for by the owner.

- Exports and smart tools can be left running with "Run in background" or Back. The editor then stays open behind a new list of projects, with its preview closed, because the tools go on from its panels. When nothing is going on for 0.6 s, it closes by itself. The tile leads back to it before that, and shows how it ended after that.
- Only one such thing runs at a time (`Work`). A second one is refused with the reason, and the AI waits for it.
- Find X9, made-up 4K clips: an 80 s export went on in the background while another project was open with its preview; "Less noise" was left running, and its edit arrived in the project.
- Emulator: grid, list and large tiles, storage, clearing temporary files and deleting a project.
- The list shows the owner's footage now, so do not take screenshots of it on the phone. Crop them to made-up projects, or read the texts.
- `uiautomator` waits until a progress bar stops, so tap by position while something is going on.

## Messages, pasting adjustments, version 0.0.1

Built on 2026-12-28, asked for by the owner. Tried by hand on the emulator with made-up projects.

- Messages are at the top (`lib/widgets/notice.dart`), under the bar with Back and Export so that these stay in reach. Each has an icon for its kind, a close button and a ring that shows how long it stays: 4 to 10 s by its length, and until closed with a screen reader. In widget tests `pumpAndSettle` runs that time out, so look for a message after a fixed `pump`.
- "Copy" on a clip, then "Paste adjustments" on another or on several marked ones. Speed is left out, because it changes the length. Findings such as objects only go along within the same footage. Keyframes keep their time from the start of the clip.
- A tool whose panel is open stays in the toolbar and is white, like a chosen tab (`ToolItem.selected`); a second tap closes the panel. No tool opens into other tools in the toolbar any more: Media is a panel with a grid (`MediaPanel`), Layers and AI tools are panels with tabs (`LayerPanel`, `AiPanel`). Media and Layers need no selected clip. A tab that cannot be used is grey and says why when tapped. "Find tool" finds what is inside them too.
- Tools are 61 instead of 76 wide; long names take what they need.
- The parts of the Adjust, Colour and Selection panels have icons (`lib/widgets/panel_tabs.dart`).
- Sliders are boxes with their name and value inside (`SettingSlider`), side by side where there is room (`packed`). A drag moves the value from where it is and a touch alone changes nothing, because the boxes cover the panel and scrolling would change values otherwise. A double tap goes back to the usual value; one undo brings the old one back. A value with keyframes is reset at the playhead only. Sliders without a usual value, such as Slip and Slide, have no reset.
- Sliders can be felt: a light tick at every twentieth of the way, a stronger one at the usual value, at the ends and on a reset (`ResetSlider`).
- Filters, LUTs, log formats and effects are cards that scroll sideways, with a picture of what they do. The picture is always the same CC0 photo, never the owner's clip. The engine makes the filter, LUT and effect cards when they are first needed (`Samples`), so they always match the real result; the log cards are drawn beforehand by `tool/samples/generate_test.dart`. If the engine fails, the plain photo stays. "Original" removes the grade.
- There are 27 transitions and 26 text motions. `Transitions.at` in `Transitions.kt` says what each transition does to its two clips; whip, zoom and spin go through `SwingPass`, which blurs along the way and fills the outside with a mirror image, on the lowest track only. Text motions are in `TextPicture.move` (the whole text) and `TextLayout.drawPieces` (lines, words, letters). Labels are in the enums in `scene_core`.
- Transitions and the Appear and Leave motions of text have cards that move (`Film`): 32 to 36 small frames at 15 a second, made by the engine one film after another when their card first comes near the screen, and kept until the app closes. With Android's "Remove animations" they stand still at a telling frame.
- "Match a photo" in Colour > Filters (`lib/grading/style_match.dart`): `matchStyle` decides what each colour of the clip should become (light by rank, a lean of shadows, middle and highlights, strength of colours, skin only half as much) and fits 12 sliders and 3 wheels to it by least squares, in an isolate. `GradeMath` repeats the shader's `graded` for this; a test in `grading_test.dart` and one in `SceneTest.kt` hold both to the same numbers, so change them together. It replaces the grade but keeps sharpness, noise, corners, the colour range and a LUT that comes first. The photo is not stored; "Same photo" uses it again until the project is closed. In an HDR timeline it judges the picture in normal colours, so the match is less exact.
- Ways of blending and the shapes of masks and selections have still cards. For a selection the rest is grey, for a mask it is cut off. People, hair, skin and clothes are a drawn figure (`PersonPicture`), so no real person is shown. Fonts are cards with the user's own words, in the Text panel and in a grid under "All fonts".
- The application ID changed to `app.singlescene.mobile` on 2026-12-28, so Android sees a new app. Projects store full paths, therefore they move by backup and restore, or by copying the files and replacing the old folder in `project.json` and `history.json`.
- The version is 0.0.1. Building with Gradle directly takes it from `android/local.properties`, which only `flutter build` renews from `pubspec.yaml`.
- Settings show the version only. The licences of the parts are still registered in `lib/main.dart`, without a page.

## Phase 8: masks, text, slow motion, proxies, backup, API key

Built on 2026-12-27, asked for by the owner. Checked on the Find X9 over mobile data.

- Cutting out a real person: clean edges, no flicker in 12 frames, no gap over 45 ms while playing. `MainPeople` drops small people that stand apart; one behind stays while touching the main person's outline.
- Smooth slow motion: made frames are 35.7 dB from the real ones, against 20.9 dB for repeated ones. About 20 ms a frame, 58 ms at worst.
- Small copies: 4 s of 4K60 HDR in 1.5 to 2 s, 32 MB to 1.4 MB.
- Backup: a project was saved, deleted and restored by hand; the other projects did not change by a byte. Copies for the preview are not in backups.
- API key: the real service rejected a made-up key over mobile data. A stand-in server on the Mac then led the phone through reading, a contact sheet, a wrong call and an edit. `--dart-define=CLAUDE_API=http://127.0.0.1:PORT` with `adb reverse` does that.
- The phone's Back now closes a panel, then the selection, and only then the project.

## Selections, free tracks and the Media tool

Built on 2026-12-27, asked for by the owner. Checked by hand on the Find X9 on a copy of a project, which was deleted.

- Selections (`Area` in the code) belong to a clip and lie on top of its own grade. The clip is drawn alone first, then each area changes a part of that, then the effects of the whole clip follow. `SceneTest` covers place, order, opacity, a clip's own mask, keyframes, effects and people.
- Two selections, one of them of people, made playing no less smooth in a screen recording than none.
- Dragging a clip to a new track, a colour layer to an empty one, and adding an empty track were tried by hand. Dragging between audio tracks was only tested without a phone.
- The computer can only be reached from outside through Tailscale, an open port or an API key instead: the owner's router answers neither NAT-PMP nor UPnP.

## Smart tools

Built on 2026-12-27, asked for by the owner. Measured on the Find X9 with made-up clips, because the owner's footage is private. No Snapdragon phone was available.

- Selecting: first touch 0.3 s, following 60 frames 5 s.
- Removing a ball in front of a detailed wall: 0.4 to 1.1 of 255 levels from the true background, with a still and with a turning camera. About 130 ms a frame at 720p and 230 ms in 4K. HDR and camera log keep their levels in all improved copies (`ColorTest`). It finds the camera's movement as one plane, so a camera that walks past things at different distances gives worse results; that was not measured. Shadows stay.
- Less noise in videos: the difference from the clean picture falls from about 5.3 to 1.9 levels, and clean clips change by 0.3. About 25 ms a frame at 720p.
- Less noise in photos: from 14.1 to 2.6 levels.
- Enlarging: 46 ms for each square of 128 pixels, so 2 s of 720 × 720 take 2 minutes. Edges get clearer than with plain scaling, but not truer; at 4 times they are sharper than the original's.
- By hand on the phone: erasing a ball by touch, enlarging with a real download while another window was in front, scopes without a clip, the toolbar's movement and pinned buttons, the list of models. The new AI tools were only tested without a real AI, and the Mac app in `/Applications` is still the build before them.
- After an object is removed, the depth of the clip is found again. Otherwise the background blur keeps the object's outline.

## More small models

Built on 2026-12-27, asked for by the owner. Measured on the Find X9 with made-up files; no Snapdragon phone was available.

- The toolbar has Media (first), Layers (text, stickers, drawing, colour layer) and AI tools (only while a clip is selected).
- With a clip selected, Marker marks the clip instead of the timeline. Clip markers are kept on the footage clock like keyframes, so they survive trimming, splitting, speed and reversing. The parts of a split clip share marker ids, which are unique per clip only.
- While a clip is edited alone (its panel is open), only that clip plays, and the picture says so.
- Fine cut out: about 37 ms a picture for the model, clearly cleaner ears and hair than the quick way in a photo. Hair, skin and clothes are findings of the kind `body`, which nothing may erase.
- Best slow motion: a made picture is 0.04 to 0.08 of 255 levels from the true one, beyond what the encoder changes, with an even movement. About 0.2 to 0.33 s a picture, on the processor.
- Brighten and clear haze: tried with made-up pictures only. At full strength a normal clip gets too bright, therefore "Half as much".
- Clean speech: 6.1 to 10.1 dB with made-up noise, about as long as the sound itself.
- Split sounds: speech from 1.5 to 8.8 dB. Together the parts are the original to 32 dB, because each is encoded. 9 s took 64 s; most of it is opening the three models.
- Exports were 43 ms late in sound on this phone, because Android's AAC encoder adds 2048 samples and does not say so. `EncoderDelay` measures it once and takes it out. Projects exported before keep it.
- By hand on a made-up project, with real downloads: fine cut out, splitting sounds, best slow motion, clothes as a selection, brightening, and cleaning the speech of a sound clip. Clearing haze was not tried by hand. The new AI tools were only tested without a real AI, and the Mac app in `/Applications` is still an older build.

## Look, large picture and hand checks

Built on 2026-12-26, after Phase 7.

- Black and white theme, and a logo that is the sister of Single Shot's (same colours and lines, a film frame instead of a disc).
- The large picture was recorded on the Find X9 at 120 frames per second while playing. Going to the larger preview takes one gap of 50 ms; the sound goes on.
- By hand on the emulator, checked against `project.json`: scrolling, splitting, trimming with ripple, reordering, duplicating, overlay, track hide and lock, linked tracks, pasting into another timeline, cloning, moving and deleting timelines, undo, a force stop right after an edit, and renaming, duplicating and deleting projects.
- That found one fault: the transition button covered the trim handles at a cut. It is now hidden next to the selected clip.
- `ColorTest` on the emulator: 3 HDR tests fail, because its decoder gives up on 10-bit video. All pass on the Find X9. Since 2026-12-28 `GpuTest` also crashes there and 3 of `MotionTest` fail, the same with the engine of commit `ab4a818`, so `tool/check_export.sh` stops before its score.
- YouTube through the Mac was tried with real videos on the Mac itself, and from the phone's code in tests. Not from the phone over Wi-Fi.

## Stabilisation and tracking (P10)

Built on 2026-12-28. How it works: ADR 0011.

- On the Find X9 with made-up clips: the camera path is at most 0.5 pixels off at 720p. Following takes about 50 ms a picture, or 110 to 125 ms with a large moving thing in front.
- By hand there, with a made-up clip: Stabilise, attaching text to a moving thing and to the scene, "Hide face" with pixels, and "Keep in middle".
- That found one fault: text slid over an object that was partly outside the picture. The side that is still seen now tells where it is.
- "Keep in middle" is slow on purpose, so quick bobbing up and down stays.
- The Find X9 writes no gyro data into its recordings.
- Not tried: real walking footage, a real face, and a real AI using these tools.

## YouTube videos, trying out, volume line, text in detail

Built on 2027-01-01 and 2027-01-02, asked for by the owner. Checked on the emulator only; the phone was not connected.

- `YouTubeTest.fetchesVideos` fetches and joins a 10 minute film in both kinds of files. Joining took 29 s until each sample's time was asked for only once; now about 6 s.
- By hand on the emulator: a 4K green screen clip was found, tried over the timeline and added in 1080p; a song was tried with the video and added.
- While trying, the preview shows a copy of the timeline that is never saved (`TryOut`). One clock, that of the timeline, moves both.
- The filter "Free to reuse" is YouTube's own Creative Commons filter. It says nothing about music that somebody used without asking.
- `sp` codes of YouTube's search address are made in `SearchFilter.code`; if filters stop working, look there first.
- Round corners are `ClipProp.corners`, drawn in the layer shader of `Compositor.kt`. Text and drawings have no visible edges, so they ignore it.
- Playlists are in `projects/playlists.json`, with titles and addresses only. A sound that YouTube removes cannot be used any more.
- Not tried: a real AI using the YouTube and playlist tools, and videos through the computer with the phone. The Mac app in /Applications must be updated for the latter.

## Photos from the web

Built on 2027-01-02, asked for by the owner, who pointed to their own image search app for the logic. Checked on the emulator only.

- The phone asks Bing's `images/async` page itself: no key, no server, no hidden browser. Adult pictures are always left out (`adlt=strict`). If nothing is found any more, look at `WebPhotos.readBing` first.
- "Free to reuse" is Bing's licence filter `license-L2_L3` (may be changed and used for business). Most of those are on Wikimedia Commons, which is then asked for makers and licences.
- Commons' own search was "too busy" in many tries, so it is not used. Its original files are refused after a few requests (429, for 10 minutes); its copies in fixed widths are not, so one of those is taken then.
- Some sites do not give out their photos. In 36 tries 3 failed; the page says so.
- The maker and the licence are saved with the media item (`sourceAuthor`), and a button copies the credit.
- The AI uses it with `search_web_photos` and `add_web_photo`.

## Every tool for the AI

Built on 2027-01-02, asked for by the owner. The tools are in `lib/ai/app_tools.dart`; buttons and AI share `lib/editor/shared_edits.dart` and methods of `EditorController`.

- A test in `test/ai_session_test.dart` fails if a new command is out of reach for the AI. A feature that is not a command needs a tool by hand.
- Not for the AI: camera, voice recording, choosing from the gallery, sharing, settings, guides and proxies.
- Exporting, saving and downloading only when asked is an instruction to the AI, not a lock. An export closes the preview meanwhile (`withoutPreview`) and goes on alone after 8 minutes, because the computer waits for 10.
- Checked on the emulator with a scripted AI through the real bridge: all tools except speech and model downloads, which the emulator cannot do. Not tried: a real AI, and the Find X9.
- The Mac app in /Applications must be updated for the new instructions and step names.

## Earlier exports

Built on 2027-01-02. Each project has an `exports.json` with gallery addresses; the videos are not copied.

- Only videos that still exist are shown. One in the gallery's bin is left out, but comes back if it is restored.
- Exports from before this version are not listed: nothing recorded which project they came from. After the app is installed anew, Android no longer lets it see its old videos.
- The player is Flutter's `video_player`. HDR videos get a surface of their own; not tried, because the emulator cannot export HDR.

## Media pool

Built on 2027-01-02, see `docs/MEDIA_POOL_PLAN.md` for the decisions.

- Files are added with `Editor.addMedia`, which is no undo step and also adds them to all undo steps. So undo never takes one out. What tools make (enlarged copies, sound effects) still goes with undo.
- Removing is done by hand in the pool and can be undone. `removed.json` remembers the files; `deleteRemoved` deletes them when the project is opened and neither `project.json` nor `history.json` names them. It deletes nothing else.

## Still open on the Find X9

- Playing an HDR export in the app.

- The AI's new tools: captions from speech and model downloads above all.

- Photos from the web.

- Everything of the section above.

- A real request with a real API key. The owner has to enter it.
- The AI over Tailscale, which is on neither device yet. The hour of background work ran over Wi-Fi.
- Our test projects and files were removed. The project that is left on the phone belongs to the owner: do not change or delete it.

- Playing with pitch and noise tools on several clips at once.
- Scanning the pairing code with the phone's camera.

- Exact copy is not offered for Dolby Vision files, because Android lists their picture twice. This was read from the code, not tried.

## Not verified

- Claude Desktop, Cursor and the Antigravity app as MCP clients. Only Claude Code was tried.
- The end of a desktop session after 30 minutes without use.

- The Mac app on another Mac, or on macOS older than 27.

- Pinch and turn on the preview, and most sliders of the Adjust panel, by hand.
- Speed, volume, snapping and pinch zoom by hand in the app. They have tests.
- A green screen with real footage: only a made-up clip was tried.
- How the sound tools and the 12 sound effects sound to a person: they were only measured, with made-up signals. This includes noise removal on a real recording.
- Beats with real music: only made-up onsets in tests and a drum loop by hand.
- Edits effects, filters and transitions panels in detail.

## Next steps

1. With the owner: a request with a real API key, and Tailscale.
2. Stabilise a real walking shot and hide a real face, and look at both.
3. Gyro data: pending until there is a file from a camera that writes it.
4. Try the vertical pinch for the height of the tracks with real fingers; it has a widget test only.
5. On-device AI (Gemini Nano) is dropped, by the owner's decision of 2026-12-28. Its usual limit of 4,000 tokens is far too small for Auto Edit.

## Handover history

None yet.
