# Testing Guide

> **Last reviewed:** 2026-12-25 · **Baseline commit:** `no-git` · **Scope:** full

- **App:** `flutter test` covers storage, editor logic and the scene sent to the engine. There are no widget tests yet.
- **Command:** `flutter test` ; engine tests and export quality: `tool/check_export.sh` with a device connected.
- **Packages:** run `dart test` inside `packages/scene_core/` and `packages/scene_bridge/`.
- **Mac app:** `swift test` in `desktop/`. `SHOTS=<folder> swift test` also draws every screen to PNG files.
- **Export quality:** `tool/check_export.sh` needs a connected device and ffmpeg with libvmaf. It fails below VMAF 95. It installs a profile build with `tool/install.sh`, which keeps the projects; a debug build no longer fits on the emulator.
- **YouTube:** `YouTubeTest` in the Android tests needs internet access and fetches one film in its smallest sizes, about 30 MB.
- **Background AI check:** `dart run test/endurance.dart 30 10.0.2.2` in `packages/scene_bridge/` prints a pairing code; needs no AI account.
- **Live AI check:** `dart run test/live_check.dart claude` (or `agy`) in `packages/scene_bridge/`. It uses the owner's account, so run it only when the bridge or providers change.
- **Not present:** integration and golden tests, CI.

## Planned

- Export quality checks with ffmpeg (VMAF, SSIM and PSNR filters are available on the current Mac).
- Hardware encoder, HDR and long background tests on a real phone. The emulator lists only software `c2.android.*` encoders.
