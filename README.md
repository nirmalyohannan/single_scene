<p align="center"><img src="assets/branding/logo_256.png" width="128" alt="Single Scene logo"></p>

<h1 align="center">Single Scene</h1>

<p align="center">A video editor and colour grading app for Android, with several timelines per project and an AI that can see your footage and edit it.</p>

> **Status:** early, but usable. It is developed and tested mainly on one phone (OPPO Find X9, Android 17) and an emulator. There is no Play Store version; you build and install it yourself.

## What it does

**Editing**
- Main track with overlay, sound and text tracks; trim, split, ripple, roll, slip and slide; speed curves, reverse, freeze frames
- Several timelines per project: clone, compare, nest, and change the shape for another platform
- Smooth slow motion that makes the missing pictures
- Keyframes, transitions, masks (also drawn by hand), selections with colours and effects of their own, blend modes, green screen, cutting out people, effects, stickers and drawings
- On phones with a strong graphics chip: select any object with a tap and follow it, blur the background by distance, remove objects, take noise out of photos, and enlarge small footage. It all happens on the phone, after downloading each model once
- Less noise in videos, on every phone
- Stabilising of shaky videos, also as if from a tripod, without a new file
- Text, stickers and pictures that go along with something in the video, or stay at a place of the scene; a person kept in the middle; a face or number plate hidden wherever it goes
- With a small download each: brighten dark footage, clear haze, slow motion that understands movement, fine edges when cutting out people, and hair, skin or clothes as a selection for colours
- Finding videos on YouTube, such as green screen effects, filtered by resolution and by licence, and adding a part of them in the size you choose
- Finding photos on the web, also ones without a background or free to reuse, and adding them at the end or on top
- Round corners and perspective for any clip, and movements with which it appears and leaves
- Undo that survives closing the app; backups of projects in one file
- Small copies of large videos for the preview, if you want them. Exports always use the originals

**Colour**
- Wheels, curves, HSL, white balance, filters, `.cube` looks, adjustment layers, grading of a chosen colour range, and matching a clip to the look of a photo
- Histogram, waveform, parade and vectorscope
- Camera log footage (O-Log, S-Log3, V-Log, C-Log3, LogC and others), HLG, HDR10 and Dolby Vision recordings that are HLG based

**Sound and text**
- 32 fonts for many scripts, your own fonts, and text effects; any colour, a shadow in detail, and your own styles in every project
- Voice-over, noise reduction, ducking, beat markers, cutting silences, sound effects
- Speech cleaned of everything else, and any sound split into speech, music and other sounds, on the phone
- Finding sound on YouTube, and trying it together with your video before adding it, and keeping it in playlists for later projects
- Volume as a line with nodes over the sound
- Captions made on the phone, with the phone's own speech model; SRT and WebVTT files

**Export**
- Up to 4K, SDR or 10-bit HDR, in the background, with no watermark
- An untouched clip is copied without encoding it again

The full list, with what is still open, is in [docs/FEATURE_TASKS.md](docs/FEATURE_TASKS.md).

## Editing with AI

Ask for an edit in the app's chat, "Auto Edit". The AI looks at pictures of your footage, reads the words said in it, and edits the timeline with the same commands as you. By default it works on a copy, and one undo takes back a whole request.

It can use all the editing tools of the app: photos from the web, sounds and videos from YouTube, beats, loudness, pauses, captions, filters, matching the colours of a photo, scopes, green screens, and export to the gallery. It exports, saves files and downloads models only when you ask for it. The camera, the microphone, choosing from your gallery, sharing and the settings stay with you.

There is no server of ours. You can choose between two ways:

- **Your Mac:** the AI runs through tools you have installed and signed in to there: [Claude Code](https://claude.com/claude-code) or Antigravity. A small Mac app in the menu bar links them to your phone.
- **Your own API key** from Anthropic: Claude works without a computer, wherever the phone is online. Each request is billed to your account, and each answer shows about what it cost. The key is kept encrypted on the phone.

AI apps that support MCP can also edit the project that is open on the phone.

<p align="center">
  <img src="docs/images/mac-menu.png" width="260" alt="The Mac app's menu: a running job, a connected phone and the use of the Claude plan">
  <img src="docs/images/mac-usage.png" width="520" alt="The Mac app's window with AI usage">
</p>
<p align="center"><sub>The Mac app, with example data</sub></p>

**What leaves the phone:** your request, the layout of the project, small pictures of the footage, the words said in it, files that you attach and, if the AI looks them up, the titles in your playlists and small pictures of web photos go to the AI service that you chose, through your Mac or, with an API key, directly. The video files themselves stay on the phone, unless you attach one. Apart from that, the app only goes online for what you or the AI look for: on YouTube, to search, to fetch sound and video, to show their pictures and to update yt-dlp; and for web photos, where your words go to Bing, the names of free photos to Wikimedia Commons, and the photo you open comes from its own site. Models are downloaded when you ask for them. More in [docs/DESKTOP_AI.md](docs/DESKTOP_AI.md).

## Install

### Phone

You need [Flutter](https://docs.flutter.dev/get-started/install) (Dart 3.13.7 or newer), the Android SDK, and a 64-bit ARM phone with Android 10 or newer.

```bash
git clone https://github.com/nirmalyohannan/single_scene.git
cd single_scene
flutter pub get
flutter build apk --release --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

The build is signed with the debug key of your computer. Use a key of your own before you pass the app on.

### Mac app, only for AI editing

You need Xcode besides Flutter, and macOS 14 or newer (tried on macOS 27 only).

```bash
desktop/build.sh --install
```

Open "Phones" in it, scan the code with the phone's camera, and press "Allow and connect". The phone and the Mac must be on the same Wi-Fi, or both on Tailscale (not tried yet).

## How it is built

| Folder | Content |
|---|---|
| `lib/` | The Flutter app |
| `android/` | The media engine in Kotlin: decoding, OpenGL rendering, sound and export |
| `packages/scene_core/` | Project model, commands, undo and AI tools; pure Dart |
| `packages/scene_bridge/` | The link between the phone and the AI tools; pure Dart |
| `desktop/` | The Mac app, in Swift |
| `docs/` | Features, plan, architecture and decisions |

Start with [the architecture](docs/ai-context/ARCHITECTURE.md) and [the decisions](docs/ai-context/decisions/README.md). The folders for iOS, web and other systems are Flutter's templates and do not work.

## Tests

```bash
flutter analyze && flutter test
(cd packages/scene_core && dart test)
(cd packages/scene_bridge && dart test)
(cd desktop && swift test)
tool/check_export.sh   # engine and export quality; needs a device and ffmpeg with libvmaf
```

## Contributing

Issues and pull requests are welcome. Please run the tests above and add some for changed behaviour. By contributing you agree that your work is under the licence below.

## Use of YouTube and web photos

Only import sound, video and photos that you have the right to use. You are responsible for following the terms of YouTube and of the other sites, and the law where you live. "Free to reuse" is what the search says; the page of a photo has the licence.

## Licence

Single Scene is free software under the [GNU General Public License, version 3](LICENSE). You may use, study, change and share it; if you share a changed version, its source must be available under the same licence. It comes without any warranty.

It contains or uses, among others:

- [youtubedl-android](https://github.com/JunkFood02/youtubedl-android) (GPL-3.0), with [yt-dlp](https://github.com/yt-dlp/yt-dlp)
- MediaPipe's selfie segmentation model ([Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0)), converted by `tool/person_model/convert.py`
- When the user downloads them: [EdgeTAM](https://huggingface.co/litert-community/MediaPipe-MaskTracker-EdgeTAM) (Apache-2.0), [MiDaS small](https://huggingface.co/litert-community/MiDaS-small) (MIT), [MI-GAN](https://huggingface.co/litert-community/MI-GAN-512-Places2-LiteRT) (MIT), [Real-ESRGAN general x4v3](https://huggingface.co/litert-community/real-esrgan-x4v3-litert) (BSD-3-Clause), [NAFNet](https://huggingface.co/litert-community/NAFNet-SIDD-width32-LiteRT) (MIT), [CPGA-Net](https://huggingface.co/litert-community/CPGA-Net-LowLight-LiteRT) (MIT), [DehazeFormer-MCT](https://huggingface.co/litert-community/DehazeFormer-MCT-LiteRT) (MIT), [RIFE 4.25 lite](https://huggingface.co/litert-community/RIFE-4.25-Lite) (MIT, changed on the phone), [MODNet](https://huggingface.co/litert-community/MODNet-LiteRT) (Apache-2.0), [Selfie multiclass](https://huggingface.co/litert-community/MediaPipe-ImageSegmenter-Selfie-Multiclass) (Apache-2.0), [CMGAN](https://huggingface.co/litert-community/CMGAN-LiteRT) (MIT) and [TIGER-DnR](https://huggingface.co/litert-community/TIGER-DnR-LiteRT) (Apache-2.0)
- [LiteRT](https://github.com/google-ai-edge/LiteRT) (Apache-2.0)
- The sample photos on the cards: [Lighthouse Zadar](https://commons.wikimedia.org/wiki/File:Lighthouse_Zadar.jpg) and [Lighthouse Chania evening sun](https://commons.wikimedia.org/wiki/File:Lighthouse_Chania_evening_sun.jpg) (CC0)
- [Phosphor icons](https://phosphoricons.com) ([MIT](assets/icons/LICENSE.txt))

Single Scene is an independent project. It is not connected to Instagram, YouTube, Google, Microsoft, Wikimedia, Anthropic or any other company named here.
