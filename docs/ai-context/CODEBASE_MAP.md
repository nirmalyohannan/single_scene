# Codebase Map

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

| Responsibility | File | Symbols |
|---|---|---|
| App entry | `lib/main.dart` | `main()`, `MyApp` |
| Template screen, to be replaced | `lib/main.dart` | `MyHomePage`, `_MyHomePageState` |
| Android entry | `android/app/src/main/kotlin/com/example/single_scene/MainActivity.kt` | `MainActivity` |
| Android permissions and services | `android/app/src/main/AndroidManifest.xml` | None declared yet |
| Time and frame rates | `packages/scene_core/lib/src/time.dart` | `ticksPerSecond`, `FrameRate` |
| Project model and rules | `packages/scene_core/lib/src/model.dart` | `Project.validate()`, `Timeline`, `Track`, `Clip` |
| All project changes | `packages/scene_core/lib/src/commands.dart` | `commandSpecs`, `runCommand()` |
| Undo, revisions, retries | `packages/scene_core/lib/src/editor.dart` | `Editor.apply()` |
| AI tool list and execution | `packages/scene_core/lib/src/tools.dart` | `ToolHost` |
| Mac bridge entry | `packages/scene_bridge/bin/scene_bridge.dart` | `main()` |
| Turns, reconnects | `packages/scene_bridge/lib/src/bridge.dart` | `Bridge` |
| Phone connection | `packages/scene_bridge/lib/src/phone_client.dart` | `PhoneClient`, `Pairing` |
| MCP server | `packages/scene_bridge/lib/src/mcp_server.dart` | `McpServer` |
| AI tools | `packages/scene_bridge/lib/src/claude_provider.dart`, `packages/scene_bridge/lib/src/agy_provider.dart` | `ClaudeProvider`, `AgyProvider` |
| Video decoding and colour conversion | `android/app/src/main/kotlin/com/example/single_scene/engine/VideoReader.kt` | `VideoReader` |
| Drawing layers | `android/app/src/main/kotlin/com/example/single_scene/engine/Compositor.kt` | `Compositor`, `LayerLook` |
| Encoding | `android/app/src/main/kotlin/com/example/single_scene/engine/VideoWriter.kt` | `VideoWriter` |
| Dependencies | `pubspec.yaml` | |
| Lint rules | `analysis_options.yaml` | |

## Coverage & confidence

All rows were read on 2026-12-25. Host projects other than Android were not mapped.
