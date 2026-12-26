# Directory Structure

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

| Path | Purpose |
|---|---|
| `lib/` | App code by area: projects, editor, data (storage), engine (channel), widgets |
| `packages/scene_core/` | Project model, commands, undo and AI tools; pure Dart |
| `packages/scene_bridge/` | Mac bridge and the phone's connection client; pure Dart |
| `desktop/` | Mac app in the menu bar, in Swift; contains and runs the bridge. `desktop/build.sh` builds it |
| `test/` | Tests for storage and the scene sent to the engine |
| `android/` | Android host project; Kotlin entry in `android/app/src/main/kotlin/com/example/single_scene/MainActivity.kt` |
| `ios/`, `macos/`, `linux/`, `windows/`, `web/` | Template host projects |
| `docs/` | Feature tasks and implementation plan |
| `docs/ai-context/` | This knowledge base |

Generated, do not edit: `.dart_tool/`, `build/` (when present), and `ephemeral` folders inside host projects.

The media engine is in `android/app/src/main/kotlin/com/example/single_scene/engine/`. Scripts are in `tool/`.
