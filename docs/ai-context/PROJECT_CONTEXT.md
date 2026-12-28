# Project Context

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

Single Scene is a mobile video editor and colour-grading app. The reference is Instagram Edits, limited to its editing features. It works on Android; see `docs/ai-context/IMPLEMENTATION_STATUS.md` for what exists.

## Requirements from the owner (2026-12-25)

1. Match the editing features and UX of Instagram Edits; nothing Instagram-linked, no templates.
2. Exports must not lose quality the way cheap editors do. Rust or Kotlin may be used.
3. Search YouTube audio in the app and import it.
4. Several timelines per project, as in Premiere Pro or DaVinci Resolve, including cloning.
5. AI editing by chat, using AI tools on a Mac through a bridge or an API key on the phone, over the internet, with per-project history. AI work continues in the background through a foreground service.
6. Persistent project context for AI sessions.

Details: [feature tasks](../FEATURE_TASKS.md), [implementation plan](../IMPLEMENTATION_PLAN.md).

## Current stack

| Item | Value | Source |
|---|---|---|
| Flutter / Dart | 3.47.8 / 3.13.7 installed; SDK constraint `^3.13.7` | `flutter --version`, `pubspec.yaml` |
| Dependencies | `file_selector`, `image_picker`, `path_provider`; LiteRT and `youtubedl-android` in the engine | `pubspec.yaml` |
| Android | Gradle 9.3.1, AGP 9.1.0, Kotlin 2.4.0, Java 17; min SDK 29, target from Flutter | `android/settings.gradle.kts`, `android/app/build.gradle.kts` |
| iOS | Deployment target 15.0 | `ios/Runner.xcodeproj/project.pbxproj` |
| Platform folders | Android, iOS, macOS, Linux, Windows, web | Repository root |

The application ID is `app.singlescene.mobile` since 2026-12-28 (before: a placeholder), and release builds use debug signing.

## Maturity

Early but usable on Android. Nearly all planned features are built; see `docs/FEATURE_TASKS.md`. The project is public on GitHub under GPL-3.0, which `youtubedl-android` requires.
