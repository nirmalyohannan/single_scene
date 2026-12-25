# Testing Guide

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

- **Existing:** one widget test, `test/widget_test.dart`, covering the template counter. It will break when the template screen is replaced; replace it at the same time.
- **Command:** `flutter test` (standard Flutter; not executed during initialization).
- **Not present:** unit, integration and golden tests, CI.

## Planned

- Unit tests for `scene_core` commands, undo and time arithmetic.
- Export quality checks with ffmpeg (VMAF, SSIM and PSNR filters are available on the current Mac).
- Hardware encoder, HDR and long background tests on a real phone. The emulator lists only software `c2.android.*` encoders.
