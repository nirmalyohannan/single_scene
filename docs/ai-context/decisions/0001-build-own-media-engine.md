# 0001. Build our own media engine in Kotlin

**Status:** Accepted
**Date:** 2026-12-25

## Context

Export quality is a core requirement, with several video tracks and HDR sources. Media3's `DefaultVideoCompositor` throws "HDR input is not supported", and `CompositionPlayer` is annotated as experimental (release notes 1.9.0).

## Decision

We will write a Kotlin engine using MediaCodec and OpenGL ES 3 with 16-bit float buffers, shared by preview and export. Media3 may still handle extraction, muxing and simple transcodes.

## Alternatives considered

| Alternative | Why not chosen |
|---|---|
| Media3 only | No multi-track HDR; preview API still experimental |
| FFmpeg with software filters | Slow on phones; preview would need a separate renderer |
| Rust with wgpu | Harder sharing of Android hardware video surfaces; extra toolchain |

## Consequences

Full control of quality and matching preview, at the cost of the largest piece of work in the project. Android only. Revisit after Phase 0 spike 1.
