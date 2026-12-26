# ADR 0008: Wrap the bridge in a native Mac app

> **Last reviewed:** 2026-12-26 · **Baseline commit:** `0a36988` · **Scope:** full

- **Status:** Accepted
- **Date:** 2026-12-26

## Context

The bridge of ADR 0003 ran in a Terminal window. The owner asked for an app with an icon in the menu bar that shows the status, connected devices, running jobs and AI usage.

## Decision

`desktop/` holds a small SwiftUI app without other libraries. It contains the compiled Dart bridge and runs it as `scene_bridge app`. The bridge writes its status as JSON lines; the app writes commands (stop a job, look for AI tools again, new pairing code). The bridge ends when its input closes, so it cannot outlive the app, not even after a crash.

A Flutter Mac app was not chosen: the menu bar and starting at login need native code anyway, and Flutter would make the app much larger. Rewriting the bridge in Swift would duplicate tested code.

## Consequences

- The bridge still works alone in Terminal.
- Building needs Xcode besides Flutter. The app is signed for this Mac only; for other Macs it would need a certificate and Apple's check.
- The app asks the user's shell for its search path, because apps do not see the places where `claude` and `agy` are.
- The bridge now keeps one link for each phone, so several phones can work at once.
