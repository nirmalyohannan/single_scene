# Implementation Status

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

| Area | Status | Evidence |
|---|---|---|
| Research and plan | Approved 2026-12-25 | [plan](../IMPLEMENTATION_PLAN.md) |
| Command core | Built and tested | `packages/scene_core/test/` |
| AI bridge | Built; tested with a stand-in for the phone | `packages/scene_bridge/test/` |
| Mac app | Built; used with the Find X9 and both AIs | `desktop/Tests/DesktopTests/DesktopTests.swift` |
| Claude with an API key | Full request on the Find X9 with a stand-in server; the real service only up to a rejected key | `test/claude_api_test.dart` |
| Backup, proxies, smooth slow motion | Built; tried on the Find X9 | `test/backup_test.dart`, `test/proxies_test.dart`, `MotionTest.kt`, `BackupTest.kt` |
| Smart tools: objects, background blur, removing, less noise, enlarging, light, haze, slow motion, speech, splitting sounds, fine cut out | Built; measured on the Find X9 with made-up clips, not on a Snapdragon | `GpuTest.kt`, `SmartTest.kt`, `test/smart_tools_test.dart`, `test/smart_models_test.dart` |
| Stabilising, attaching, keeping in the middle, hiding | Built; measured and tried by hand on the Find X9 with made-up clips, not on real footage | `CameraTest.kt`, `test/follow_test.dart` |
| Auto Edit (AI) in the app | Pairing, chat, history, files of any kind, instructions, changing AI, model and effort, copy by default, background service; run with both real AIs | `test/ai_session_test.dart`, `test/auto_edit_page_test.dart` |
| Media engine | Layers, cuts, images, rotation, sound, preview and export, in normal colours and HDR (HLG) | `android/app/src/androidTest/kotlin/com/example/single_scene/engine/` |
| YouTube audio | Spike: update, search and fetch work on the emulator | `android/app/src/androidTest/kotlin/com/example/single_scene/youtube/YoutubeTest.kt` |
| Project storage | Atomic autosave; media copied into the project | `test/project_store_test.dart` |
| Project list, editor, export sheet | Partial: main flow works on the emulator; no widget tests | `lib/projects/`, `lib/editor/` |
| Other features | Not started | [feature tasks](../FEATURE_TASKS.md) |

Tick features off in the feature task list; summarize by area here.

## Debt and risks

- Placeholder application ID and debug release signing in `android/app/build.gradle.kts`.
- Technical risks: section 7 of the plan.

## Coverage & confidence

Verified on 2026-12-25 by reading `lib/`, `test/` and the Android build files.
