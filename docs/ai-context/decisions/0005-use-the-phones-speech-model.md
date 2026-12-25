# ADR 0005: Use the phone's own speech model for captions

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `3e0c1f7` · **Scope:** full

- **Status:** Accepted
- **Date:** 2026-12-25

## Context

Captions from speech need a speech model with word times. The choices were a model that the app downloads (sherpa-onnx with Whisper), Google's ML Kit, or the model that is already on the phone.

## Decision

The owner's instruction was: "Use built in model only if available." We read it as the phone's own model, through Android's on-device `SpeechRecognizer`. The app downloads no model, sends no sound out, and hides the feature if the phone has no installed language.

## Consequences

- No new dependency, and nothing to download.
- It needs Android 14 or newer, because older versions give no word times.
- Quality and languages depend on the phone. The Find X9 is not checked yet.
- "Available" means that the model answered with an installed language. The emulator names a model but never answers, so there is a time limit.
- Subtitle files work on every phone.
