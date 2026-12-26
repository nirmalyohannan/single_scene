# ADR 0006: Convert all footage in one shader step

> **Last reviewed:** 2026-12-26 · **Baseline commit:** `27dac74` · **Scope:** full

- **Status:** Accepted
- **Date:** 2026-12-26

## Context

Phones record normal video, HDR (HLG, PQ) and camera log. A timeline can mix them, and grading must behave the same for each. The Find X9's decoder also turns HDR into normal colours by itself when the GPU reads its output, and no setting switches that off.

## Decision

- The engine reads the raw YUV values, and one shader step (`Footage`, `FootageConverter`) turns any footage into the colours of the frame: BT.709 for a normal timeline, HLG BT.2020 for an HDR one. Grading comes after it.
- How a file was recorded belongs to the file (`MediaItem.log`), not to a clip's grade. HDR belongs to the timeline (`Timeline.hdr`).
- `HdrLabel` hides the HDR label in the HEVC data handed to the decoder, so that the decoder leaves the values alone. The file is never changed.
- With `GL_EXT_YUV_target` the frames stay on the GPU (`VideoCopy`). Without it, they are copied through memory.

## Consequences

- White paper in HDR footage becomes normal white, and brighter light is rolled off softly in a normal timeline.
- The preview shows an HDR timeline in normal colours.
- HDR video in another format than HEVC takes the slower path through memory.
- Dolby Vision is decoded as plain HEVC. Checked with a recording from the Find X9.
- Samsung Log and DJI D-Log are missing, because no reliable formula was found. A `.cube` file works for them.
