# Architecture

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

## Current

One Dart file. `main()` runs `MyApp`, which shows `MyHomePage`, a counter using `setState` `[Verified: lib/main.dart]`. On Android, `MainActivity` is an empty `FlutterActivity` subclass. There is no persistence, networking, native code or background service.

## Planned (not built)

The design lives in the [implementation plan](../IMPLEMENTATION_PLAN.md). In short:

- Flutter UI over `scene_core`, a pure Dart package holding the project model and commands.
- UI and AI both change projects only through those commands.
- A Kotlin media engine does decoding, GPU compositing and encoding; preview and export share shaders.
- A Dart bridge on the Mac runs `claude` or `agy` and exposes a localhost MCP server. The phone keeps the project and executes the tools.
- Foreground services: `connectedDevice` for AI sessions, `mediaProcessing` for export.

Reasons are in [decisions](decisions/README.md). The owner accepted them on 2026-12-25; none is built yet.

## Coverage & confidence

- **Analyzed in depth:** `lib/`, `test/`, Android build files and manifest.
- **Skimmed:** `ios/` deployment target only.
- **Not investigated:** `macos/`, `linux/`, `windows/`, `web/` (template folders).
- **Open questions:** see section 8 of the plan.
