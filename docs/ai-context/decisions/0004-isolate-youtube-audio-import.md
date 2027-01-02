# 0004. Isolate YouTube audio import

**Status:** Accepted
**Date:** 2026-12-25

## Context

YouTube changes often break extractors: yt-dlp 2025.01.12 failed on 2026-12-25 while 2026.12.12 worked. YouTube's developer policies forbid downloading without approval. `youtubedl-android` and NewPipeExtractor are GPL-3.0.

## Decision

We will put YouTube behind an `AudioSourceProvider` interface with on-device yt-dlp first and the Mac bridge as fallback, and update the extractor separately from the app. The owner chose direct installs only, so there is one build.

## Alternatives considered

| Alternative | Why not chosen |
|---|---|
| NewPipeExtractor as the default | Actively released, but the owner suggested yt-dlp; kept in reserve |
| Mac bridge only | Import would not work without the Mac |

## Consequences

The bridge downloads its own yt-dlp from the project's releases, checks its SHA-256, and renews it after three days. It does not use or change a copy that the user installed, because those are often too old for YouTube.

Since 2027-01-02 videos come the same way. YouTube keeps large pictures apart from their sound, so both are fetched and joined by Android's `MediaMuxer` without coding again: H.264 and AAC in MP4, VP9 or AV1 and Opus in WebM. HDR versions are left out. The AI has the tools `search_youtube` and `add_from_youtube`, which the app runs itself; they use the same interface.

Import can be repaired quickly. GPL terms apply when distributing a build that contains these libraries.
