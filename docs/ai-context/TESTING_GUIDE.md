# Testing Guide

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

- **Existing:** one widget test, `test/widget_test.dart`, covering the template counter. It will break when the template screen is replaced; replace it at the same time.
- **Command:** `flutter test` (standard Flutter; not executed during initialization).
- **Packages:** run `dart test` inside `packages/scene_core/` and `packages/scene_bridge/`.
- **Export quality:** `tool/check_export.sh` needs a connected device and ffmpeg with libvmaf. It fails below VMAF 95.
- **YouTube:** `YoutubeTest` in the Android tests needs internet access and reads about 10 KB of one video.
- **Live AI check:** `dart run test/live_check.dart claude` (or `agy`) in `packages/scene_bridge/`. It uses the owner's account, so run it only when the bridge or providers change.
- **Not present:** integration and golden tests, CI.

## Planned

- Export quality checks with ffmpeg (VMAF, SSIM and PSNR filters are available on the current Mac).
- Hardware encoder, HDR and long background tests on a real phone. The emulator lists only software `c2.android.*` encoders.
