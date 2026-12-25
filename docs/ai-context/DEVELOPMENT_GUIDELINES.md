# Development Guidelines

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

## In use now

- Lints: `flutter_lints` through `analysis_options.yaml`; host folders and `build/` are excluded from analysis.
- No CI, formatter configuration, or environment variables.
- Git: commit after each milestone (owner's instruction, 2026-12-25). No remote; do not push.

## Commands

Standard Flutter commands; none were run during initialization.

| Task | Command |
|---|---|
| Get packages | `flutter pub get` |
| Run | `flutter run` |
| Analyze | `flutter analyze` |

## Agreed constraints

From the owner's request:

- When using Instagram Edits on the emulator for reference, never post, share or export to Instagram.
- Export quality comes first.
- Direct installs only, Android only, and no server that the owner must run.
- Checks that need a real phone wait for the owner's Oppo Find X9. Record them as pending in `docs/ai-context/CURRENT_STATE.md`.

## Proposed rules (not yet practised)

- Change projects only through commands in `scene_core`.
- Export must read original media, never proxies.
- Keep `scene_core` free of Flutter imports.
- Never store AI provider credentials in the app or bridge.
