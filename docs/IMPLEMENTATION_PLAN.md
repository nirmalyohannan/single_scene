# Implementation plan

Written 2026-12-25. Status: approved by the owner on 2026-12-25. Features: [FEATURE_TASKS.md](FEATURE_TASKS.md). Reasons: [decisions](ai-context/decisions/README.md).

## 1. Shape of the system

```text
Android phone                                        Mac
┌───────────────────────────────────────┐            ┌──────────────────────────┐
│ Flutter UI (editor, timelines, chat)  │            │ Bridge (Dart executable) │
│        │ commands                     │  WebSocket │  pairing, sessions       │
│ scene_core (pure Dart)                │◄──────────►│  MCP server (localhost)  │
│  project, timelines, undo, tools      │  encrypted │  runs claude / agy       │
│        │ render graph                 │            └────────────┬─────────────┘
│ Kotlin engine: decode, GPU, encode    │                         │ MCP
│ Foreground services                   │            Claude Code, agy, other clients
└───────────────────────────────────────┘
```

| Part | Language | Why |
|---|---|---|
| UI | Flutter | Existing project |
| `scene_core`: model, commands, undo, evaluation, tool schemas | Pure Dart package | Shared by app and bridge, testable without a device |
| Media engine | Kotlin + OpenGL ES 3 | Direct access to MediaCodec hardware codecs and GPU surfaces |
| Bridge | Dart, compiled to one executable | Reuses `scene_core` protocol types |
| Audio analysis and DSP | Rust, only if profiling shows a need | Avoids a second native toolchain on day one |

**Rule:** the UI and the AI change a project only through the same commands. That gives undo, autosave, chat edits and tests one path. FilmCraft works this way too: its README says every menu item, button and drag is a command.

**Android first.** iOS needs a second media engine, and iOS does not allow this kind of long-running background session. `scene_core`, UI and bridge stay portable.

## 2. Video quality

Why not just use Media3 Transformer? Its `DefaultVideoCompositor` throws "HDR input is not supported" (checked in the release branch), and `CompositionPlayer` is still marked experimental. A two-track HDR edit would be downgraded. So we write our own compositor and may still use Media3 for extraction, muxing and simple transcodes.

1. Originals are never modified. Proxies are for preview only; export always decodes originals.
2. One decode and one encode per export. No intermediate lossy files.
3. All grading and compositing in 16-bit float, in one shader pass chain. Dither when going to 8-bit.
4. Preview and export run the same shaders.
5. Track colour primaries, transfer and range from input to output metadata.
6. Default bitrate is based on the source and output size, never a fixed low number. HEVC preferred; 10-bit when the source is 10-bit.
7. No upscaling or frame-rate change without telling the user.
8. An untouched clip is copied, not re-encoded, when the container allows it.
9. Ask the device what its encoder supports. If something must be reduced, say so before exporting.
10. Audio mixes in float at 48 kHz and exports as high-bitrate AAC.

**Checks:** ffmpeg on this Mac has libvmaf, SSIM and PSNR. Export golden clips, compare with a reference, and fail on a drop. Proposed starting gate: VMAF ≥ 95 at default settings; tune it in Phase 0. The emulator exposes only software `c2.android.*` encoders, so quality, HDR and speed must be tested on a real phone.

## 3. Project model

```text
Project ─ media pool (original path, proxy, metadata, source URL)
        ├ timelines[] ─ tracks[] ─ clips[] ─ effects, grade, keyframes
        ├ command log (undo, revisions)
        └ chat threads[] ─ messages
```

- Cloning a timeline copies clips with new IDs and keeps references to the same media, so it is quick and small.
- Time is stored as integers, with frame rates as fractions. Floating-point seconds drift at 29.97 fps.
- Storage: SQLite, one snapshot plus a command log per project. Media stays as files.
- Every change raises a revision number. A command based on an old revision is rejected, so the AI cannot overwrite your newer edit.

## 4. YouTube audio

Tested today, listing only, nothing downloaded:

| yt-dlp | Search | Audio formats |
|---|---|---|
| 2025.01.12 (installed on this Mac) | Works | **Fails**: "No video formats found" |
| 2026.12.12 + Node.js | Not retested | Works: AAC 130k, Opus ~106k |

So the extractor must be updatable on its own, and needs a JavaScript runtime.

- **Default:** on-device through `youtubedl-android` 0.18.1, which added QuickJS and 16 KB page support. Its last release was 2025-11-16, so Phase 0 must prove it can run a current yt-dlp.
- **Fallback:** when paired, the Mac bridge runs yt-dlp and sends the file to the phone.
- **Reserve:** NewPipeExtractor, last released 2026-12-19.
- All sit behind one `AudioSourceProvider` interface.

**Known risks.** YouTube's developer policies forbid downloading its audiovisual content without written approval, and both Android libraries are GPL-3.0, which affects a closed-source release. The app is installed directly, so there is one build with the feature. Users also need rights to the music they publish.

## 5. AI editing through the Mac

### Flow

1. The bridge shows a QR code; the phone scans it and stores a key.
2. You type in the project chat. The phone sends it to the bridge.
3. The bridge runs the chosen CLI with your own login.
4. The CLI calls tools on the bridge's local MCP server. The bridge forwards them to the phone.
5. The phone runs them as commands and returns results, including rendered frames.
6. Text and tool activity stream back to the chat.

The project stays on the phone. Prompts, tool results and any frames the AI asks for go to the AI provider; the app must say so at pairing.

### Providers

| Provider | How | Status |
|---|---|---|
| Claude Code 2.1.358 | `claude -p`, stream-json in and out, `--mcp-config`, `--strict-mcp-config`, `--tools`, `--resume` | Works end to end with a toy project on the Mac (2026-12-25) |
| Antigravity CLI 1.6.4 | `agy acp` (Agent Client Protocol); the MCP server is passed per session, so its saved config is not changed | Works end to end with a toy project on the Mac (2026-12-25) |
| Claude Desktop, Antigravity app | Connect as MCP clients | You prompt **in that app** and it edits the phone project. I found no documented way for our chat to send prompts into them |

Built-in CLI tools (shell, file access) are disabled for `claude`, so a chat can only edit the project. `agy` cannot switch its tools off. The bridge approves only calls to our MCP server and refuses commands and file changes, but `agy` can still read some files without asking, and allow rules in the owner's own `agy` settings may apply. Never use `--dangerously-skip-permissions`.

**Login rule:** Anthropic's docs do not let third-party developers offer Claude.ai login or route requests through users' subscription credentials. They do allow a user to sign in to the unmodified Claude Code themselves. The bridge therefore never touches credentials. Get this confirmed before distributing the bridge to other people; API keys are the documented route for products.

### Tools

About 25 typed tools, not hundreds: read project and timeline; clone timeline; add, split, trim, move and delete clips; set properties and keyframes; set grade; add text and captions; import audio; `render_frame`, `contact_sheet`, `get_transcript`, `get_beats`, `get_scopes`; undo. A batch tool applies several commands atomically.

**Safety:** the AI works on a cloned timeline by default, one undo reverts a turn, and deleting projects needs your tap. Exporting, saving files and styles and downloading models are for when you ask for them in the chat (changed on 2027-01-02, when the owner wanted the AI to have every tool). That is an instruction to the AI, not a lock.

### Chat history

The phone stores all messages, linked to the project and to the CLI's session ID. Next time, the bridge resumes that session. If the session is gone, or you change provider, it starts a new one with a short summary.

### Connection

- **Same Wi-Fi:** local discovery, then an authenticated, encrypted WebSocket.
- **Away from home, first version:** a private network such as Tailscale; no server for us to run.
- Never expose the MCP server beyond localhost. Every tool call has an ID, so a retry after a dropout does not apply twice. The Mac must be awake.

### Staying alive in the background

| Job | Service type | Limit |
|---|---|---|
| AI session | `connectedDevice` | Docs list no time limit; allows a network connection to an external device; needs `CHANGE_NETWORK_STATE` or similar |
| Export | `mediaProcessing` | 6 hours per 24 |

The service, not the screen, must own the Flutter engine; otherwise closing the screen can stop command handling. Start it while the app is visible, show a notification with Stop, hold wake and Wi-Fi locks only during a turn, and save after every command. Some phone makers still kill such apps, so recovery must work.

## 6. Phases

Each phase ends with a working app and its exit check met.

| Phase | Build | Exit check |
|---|---|---|
| **0. Prove the risks** | Four small spikes, below | All four pass, or the plan changes; phone-only checks may stay pending |
| **1. Core editor** | `scene_core`, storage, import, proxies, timeline UI, multiple timelines, SDR export | Cut, clone a timeline, reopen after a force-stop, export 4K |
| **2. Editing depth** | Overlays, transform, keyframes, transitions, speed, audio mixing | 3 video + 3 audio tracks preview smoothly on the test phone |
| **3. Colour and quality** | Full grading, LUTs, scopes, 10-bit and HDR export | Quality gate passes; preview matches export |
| **4. Text, captions, effects** | Text, captions, masks, green screen, beats, silence cutting | Captioned, beat-cut video made fully in the app |
| **5. YouTube audio** | Search, preview, import, updates | Search to timeline; extractor updates without an app release |
| **6. AI bridge** | Bridge, chat, history, tools, background service | Prompt, lock the phone, AI finishes, one undo reverts |
| **7. Extras** | Cutout, nested timelines, camera, batch export | Per feature |
| **8. Second round** | Hand-drawn masks, fonts and text effects, smooth slow motion, proxies, backup, API key | Per feature |
| **9. Smart tools** | Selecting and following objects, background blur, removing objects, less noise, enlarging, brightening, haze, slow motion, speech, splitting sounds, fine cut out | Per feature; see sections 10 and 12 of FEATURE_TASKS.md |
| **10. Stabilisation and tracking** | Camera path, stabilisation, text and stickers that follow, keeping a subject in place, gyro data | Shake and place measured on made-up clips with known movement; see section 11 of FEATURE_TASKS.md |

Phase 6 depends only on Phase 1, so it can move ahead of 3 to 5 if AI matters more to you.

### Phase 0 spikes

1. **Engine:** two 4K tracks, one with a colour shader, shown in Flutter and exported by the same code. Include 10-bit HDR.
2. **AI loop:** phone → bridge → `claude` → MCP → phone changes a toy project, and again with `agy`.
3. **Background:** that loop keeps running for an hour with the screen off and the app swiped away.
4. **YouTube:** on-device search and import with a current yt-dlp.

Spikes 1 and 3 need a real Android phone.

## 7. Main risks

| Risk | Response |
|---|---|
| Custom engine is the largest piece of work | Spike first; small effect set; engine behind an interface |
| Phones differ in codecs and HDR | Query capabilities; test on several devices; visible fallbacks |
| Too many 4K decoders at once | Proxies; limit live decoders; measure |
| YouTube changes break import | Independent updates; Mac fallback |
| CLI output or flags change | One adapter per provider; version check |
| Private footage reaches an AI provider | Consent at pairing; low-resolution frames; log of what was sent |

## 8. Owner decisions (2026-12-25)

1. **Direct install only**, no Play Store. One build, with YouTube import included. GPL-3.0 terms still apply if the APK is given to others.
2. **Test phone: Oppo Find X9**, available later. Work that needs a real phone is postponed, listed as pending, and never marked as passed from emulator results.
3. **Android only for now**; iOS is unlikely.
4. **No server to run.** Same Wi-Fi first, Tailscale away from home. The relay is dropped.
5. **All phases in order**, with a commit after each milestone.
