# Architecture

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

## Current

`ProjectsPage` opens `EditorPage`, whose `EditorController` changes the project only through `scene_core` commands, saves it with `ProjectStore`, and sends the open timeline to Kotlin over the `single_scene/engine` channel. In Kotlin, `PreviewPlayer` and `Exporter` share `SceneRenderer` and `AudioMixer`, so preview and export use the same drawing code. `AppEngine` owns the Flutter engine for the whole process, and `ExportService` keeps the process alive during an export. `AiSession` belongs to the app, so a request outlives the editor screen; it runs AI tools on the open `Editor`, refuses changes to the original timelines, and `AiService` keeps the process alive meanwhile.

## Planned (not built)

The design lives in the [implementation plan](../IMPLEMENTATION_PLAN.md). In short:

- Flutter UI over `scene_core`, a pure Dart package holding the project model and commands.
- UI and AI both change projects only through those commands.
- A Kotlin media engine does decoding, GPU compositing and encoding; preview and export share shaders.
- A Dart bridge on the Mac runs `claude` or `agy` and exposes a localhost MCP server. The phone keeps the project and executes the tools. The Mac app in `desktop/` contains the bridge, runs it and shows its status (ADR 0008).
- Without a Mac, the phone can talk to Anthropic itself, with the user's key and the same tools (ADR 0009).
- Foreground services: `connectedDevice` for AI sessions, `mediaProcessing` for export.

Reasons are in [decisions](decisions/README.md). The owner accepted them on 2026-12-25; none is built yet.

## Coverage & confidence

- **Analyzed in depth:** `lib/`, `test/`, Android build files and manifest.
- **Skimmed:** `ios/` deployment target only.
- **Not investigated:** `macos/`, `linux/`, `windows/`, `web/` (template folders).
- **Open questions:** see section 8 of the plan.
