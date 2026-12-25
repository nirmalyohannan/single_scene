# 0002. Share one Dart command core

**Status:** Accepted
**Date:** 2026-12-25

## Context

The UI, undo, autosave, multiple timelines and AI all change the same project. The bridge also needs the protocol types.

## Decision

We will keep the project model and all changes to it in a pure Dart package, `scene_core`. UI and AI use the same commands.

## Alternatives considered

| Alternative | Why not chosen |
|---|---|
| Rust core | Adds a binding layer for small data that does not need the speed |
| Kotlin core | Not reusable by the bridge or iOS |

## Consequences

Testable without a device and one undo path. The Flutter engine must be owned by the foreground service so commands keep running in the background.
