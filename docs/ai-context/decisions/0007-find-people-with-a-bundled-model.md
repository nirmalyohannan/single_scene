# ADR 0007: Find people with a small model inside the app

> **Last reviewed:** 2026-12-26 · **Baseline commit:** `2897901` · **Scope:** full

- **Status:** Accepted
- **Date:** 2026-12-26

## Context

Cutting a person out of a clip needs a model that finds people in every frame, on the phone. ADR 0005 keeps to the phone's own speech model, but Android has no such model for pictures. The choices were ML Kit, MediaPipe, or running a model ourselves.

## Decision

The app contains MediaPipe's selfie segmenter (250 KB, Apache 2.0) and runs it with LiteRT 1.4.1 (4 MB). ML Kit was not examined closely. MediaPipe's own library adds about 13 MB and depends on a component that can send reports to Google, so it is not used.

One layer of the model exists only in MediaPipe. `tool/person_model/convert.py` replaces it with the standard one; the answers differ by less than 0.00001 (`compare.py`).

## Consequences

- Nothing is downloaded and no picture leaves the phone.
- It finds people only, not pets or things, and best when they are near the camera.
- The answer has 256 × 256 points. The shader sharpens its edge with the colours of the picture, so fine hair stays approximate.
- Each frame is judged alone, so edges can flicker in moving video.
- The preview and the export wait for the model at every frame: 7 ms on the Find X9.
